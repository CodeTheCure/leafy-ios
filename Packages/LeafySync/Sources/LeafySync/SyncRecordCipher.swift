import Foundation
import LeafyCore

/// Why a record couldn't be sealed or opened. Opening failures mean "skip and log", never crash.
public enum SyncRecordError: Error, Equatable, Sendable, LocalizedError {
    case invalidId(String)
    /// A collection this build doesn't know — ignored, not an error worth surfacing.
    case unknownCollection(String)
    case tooLarge(bytes: Int)
    case notAJSONObject
    case undecryptable
    case malformed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidId: return "A record has an id the sync server can't store."
        case .unknownCollection(let name): return "Records in “\(name)” aren't used by this version of Leafy."
        case .tooLarge(let bytes): return "A record is too large to sync (\(bytes) bytes)."
        case .notAJSONObject: return "A synced record isn't a JSON object."
        case .undecryptable: return "A synced record couldn't be decrypted."
        case .malformed(let detail): return "A synced record is malformed (\(detail))."
        }
    }

    /// Unknown collections are expected (newer desktop builds) and are ignored quietly.
    public var isIgnorable: Bool {
        if case .unknownCollection = self { return true }
        return false
    }
}

/// Seals pending records into push items and opens pulled rows, per docs/SYNC.md §3:
/// `ct = base64(AES-256-GCM(DEK, nonce, UTF-8 JSON, aad = LeafySync.recordAAD) ‖ tag)`.
public struct SyncRecordCipher: Sendable {
    public let userId: String
    private let dataKey: SyncDataKey
    private let random: SyncRandom

    public init(userId: String, dataKey: SyncDataKey, random: SyncRandom = .system) {
        self.userId = userId
        self.dataKey = dataKey
        self.random = random
    }

    /// A fresh random nonce every call (never reused). Tombstones always encrypt `{}`.
    public func seal(_ record: SyncPlainRecord) throws -> SyncPushItem {
        guard LeafySync.isValidRecordId(record.id) else { throw SyncRecordError.invalidId(record.id) }
        let plaintext = record.deleted ? RecordCodec.emptyObject : record.json
        guard plaintext.count <= LeafySync.maxPlaintextBytes else { throw SyncRecordError.tooLarge(bytes: plaintext.count) }
        let nonce = try random.bytes(SyncCrypto.nonceLength)
        let aad = LeafySync.recordAAD(userId: userId, collection: record.collection.rawValue, id: record.id,
                                      modifiedAt: record.modifiedAt, deviceId: record.deviceId, deleted: record.deleted)
        let sealed = try SyncCrypto.seal(plaintext, key: dataKey.symmetricKey, nonce: nonce, aad: aad)
        return SyncPushItem(id: record.id, collection: record.collection.rawValue, nonce: SyncCrypto.base64(nonce),
                            ct: SyncCrypto.base64(sealed), modifiedAt: record.modifiedAt, deviceId: record.deviceId,
                            deleted: record.deleted)
    }

    /// Validates, decrypts and checks a pulled row. Tombstones come back as `{}`.
    public func open(_ row: SyncRecordRow) throws -> SyncPlainRecord {
        guard let collection = SyncCollection(rawValue: row.collection) else {
            throw SyncRecordError.unknownCollection(row.collection)
        }
        guard LeafySync.isValidRecordId(row.id) else { throw SyncRecordError.invalidId(row.id) }
        guard row.ct.utf8.count <= LeafySync.maxCiphertextCharacters else {
            throw SyncRecordError.tooLarge(bytes: row.ct.utf8.count)
        }
        guard !row.deviceId.isEmpty, row.modifiedAt > 0 else { throw SyncRecordError.malformed("version") }
        guard let nonce = Data(base64Encoded: row.nonce), nonce.count == SyncCrypto.nonceLength else {
            throw SyncRecordError.malformed("nonce")
        }
        guard let sealed = Data(base64Encoded: row.ct) else { throw SyncRecordError.malformed("ct") }
        let aad = LeafySync.recordAAD(userId: userId, collection: row.collection, id: row.id, modifiedAt: row.modifiedAt,
                                      deviceId: row.deviceId, deleted: row.deleted)
        let plaintext: Data
        do {
            plaintext = try SyncCrypto.open(sealed, key: dataKey.symmetricKey, nonce: nonce, aad: aad)
        } catch {
            throw SyncRecordError.undecryptable
        }
        guard plaintext.count <= LeafySync.maxPlaintextBytes else { throw SyncRecordError.tooLarge(bytes: plaintext.count) }
        guard let object = RecordCodec.object(from: plaintext) else { throw SyncRecordError.notAJSONObject }
        // Only a deletion is empty, and a deletion is always empty.
        guard object.isEmpty == row.deleted else { throw SyncRecordError.malformed("deleted") }
        if row.deleted {
            return SyncPlainRecord(id: row.id, collection: collection, json: RecordCodec.emptyObject,
                                   modifiedAt: row.modifiedAt, deviceId: row.deviceId, deleted: true)
        }
        return SyncPlainRecord(id: row.id, collection: collection, json: plaintext, modifiedAt: row.modifiedAt,
                               deviceId: row.deviceId, deleted: false)
    }
}
