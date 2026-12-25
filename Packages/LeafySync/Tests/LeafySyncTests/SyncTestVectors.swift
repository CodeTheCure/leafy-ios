import Foundation
import LeafySync

/// `docs/sync-test-vectors.json` (copied into the test bundle). Fake fixed keys — tests only.
struct SyncTestVectors: Decodable {
    struct Hex: Decodable { var hex: String }
    struct RecoveryKeyVector: Decodable { var hex: String; var text: String }
    struct KEK: Decodable { var info: String; var saltB64: String; var hex: String }
    struct Wrap: Decodable { var aad: String; var nonceB64: String; var ctB64: String }
    struct Record: Decodable {
        var collection: String
        var id: String
        var modifiedAt: Int64
        var deviceId: String
        var deleted: Bool
        var aad: String
        var nonceB64: String
        var plaintextJson: String
        var ctB64: String
    }

    var userId: String
    var recoveryKey: RecoveryKeyVector
    var dek: Hex
    var kek: KEK
    var wrap: Wrap
    var record: Record

    static func load() throws -> SyncTestVectors {
        guard let url = Bundle.module.url(forResource: "sync-test-vectors", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(SyncTestVectors.self, from: Data(contentsOf: url))
    }

    func recoveryKeyValue() throws -> RecoveryKey { try RecoveryKey(bytes: Data(hex: recoveryKey.hex)) }
    func dataKey() throws -> SyncDataKey { try SyncDataKey(rawBytes: Data(hex: dek.hex)) }
    func salt() throws -> Data { try SyncCrypto.decodeBase64(kek.saltB64, field: "salt") }
    func wrapNonce() throws -> Data { try SyncCrypto.decodeBase64(wrap.nonceB64, field: "nonce") }
    func recordNonce() throws -> Data { try SyncCrypto.decodeBase64(record.nonceB64, field: "nonce") }

    /// The vector's `key_vault` row.
    var vaultRow: SyncKeyVaultRow {
        SyncKeyVaultRow(kekSalt: kek.saltB64, wrapNonce: wrap.nonceB64, wrappedDek: wrap.ctB64)
    }

    /// The vector's `records` row.
    var recordRow: SyncRecordRow {
        SyncRecordRow(id: record.id, collection: record.collection, nonce: record.nonceB64, ct: record.ctB64,
                      modifiedAt: record.modifiedAt, deviceId: record.deviceId, deleted: record.deleted, seq: 1)
    }
}

extension Data {
    init(hex: String) {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index..<next], radix: 16) ?? 0)
            index = next
        }
        self.init(bytes)
    }

    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
