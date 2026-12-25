import Foundation
import LeafyCore

/// A decrypted (or not-yet-encrypted) record: the plaintext half of a `records` row.
public struct SyncPlainRecord: Hashable, Sendable {
    public var id: String
    public var collection: SyncCollection
    /// UTF-8 JSON of the item; `{}` for tombstones.
    public var json: Data
    public var modifiedAt: Int64
    public var deviceId: String
    public var deleted: Bool

    public init(id: String, collection: SyncCollection, json: Data, modifiedAt: Int64, deviceId: String, deleted: Bool) {
        self.id = id
        self.collection = collection
        self.json = json
        self.modifiedAt = modifiedAt
        self.deviceId = deviceId
        self.deleted = deleted
    }

    public var version: RecordVersion { RecordVersion(modifiedAt: modifiedAt, deviceId: deviceId) }
}

/// One `public.records` row as PostgREST returns it (snake_case). Only ciphertext — never plaintext.
public struct SyncRecordRow: Codable, Hashable, Sendable {
    public var id: String
    public var collection: String
    public var nonce: String
    public var ct: String
    public var schemaVersion: Int
    public var modifiedAt: Int64
    public var deviceId: String
    public var deleted: Bool
    public var seq: Int64

    enum CodingKeys: String, CodingKey {
        case id, collection, nonce, ct
        case schemaVersion = "schema_version"
        case modifiedAt = "modified_at"
        case deviceId = "device_id"
        case deleted, seq
    }

    public init(id: String, collection: String, nonce: String, ct: String, schemaVersion: Int = LeafySync.schemaVersion,
                modifiedAt: Int64, deviceId: String, deleted: Bool, seq: Int64) {
        self.id = id
        self.collection = collection
        self.nonce = nonce
        self.ct = ct
        self.schemaVersion = schemaVersion
        self.modifiedAt = modifiedAt
        self.deviceId = deviceId
        self.deleted = deleted
        self.seq = seq
    }

    /// The row the server stores for a pushed item, given the `seq` it assigned.
    public init(item: SyncPushItem, seq: Int64) {
        self.init(id: item.id, collection: item.collection, nonce: item.nonce, ct: item.ct,
                  schemaVersion: item.schemaVersion, modifiedAt: item.modifiedAt, deviceId: item.deviceId,
                  deleted: item.deleted, seq: seq)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        collection = try container.decode(String.self, forKey: .collection)
        nonce = try container.decode(String.self, forKey: .nonce)
        ct = try container.decode(String.self, forKey: .ct)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? LeafySync.schemaVersion
        modifiedAt = try SyncWire.decodeInt64(container, .modifiedAt)
        deviceId = try container.decode(String.self, forKey: .deviceId)
        deleted = try container.decodeIfPresent(Bool.self, forKey: .deleted) ?? false
        seq = try SyncWire.decodeInt64(container, .seq)
    }

    public var version: RecordVersion { RecordVersion(modifiedAt: modifiedAt, deviceId: deviceId) }
}

/// One element of `push_records(items jsonb)`.
public struct SyncPushItem: Codable, Hashable, Sendable {
    public var id: String
    public var collection: String
    public var nonce: String
    public var ct: String
    public var schemaVersion: Int
    public var modifiedAt: Int64
    public var deviceId: String
    public var deleted: Bool

    enum CodingKeys: String, CodingKey {
        case id, collection, nonce, ct
        case schemaVersion = "schema_version"
        case modifiedAt = "modified_at"
        case deviceId = "device_id"
        case deleted
    }

    public init(id: String, collection: String, nonce: String, ct: String, schemaVersion: Int = LeafySync.schemaVersion,
                modifiedAt: Int64, deviceId: String, deleted: Bool) {
        self.id = id
        self.collection = collection
        self.nonce = nonce
        self.ct = ct
        self.schemaVersion = schemaVersion
        self.modifiedAt = modifiedAt
        self.deviceId = deviceId
        self.deleted = deleted
    }

    public var version: RecordVersion { RecordVersion(modifiedAt: modifiedAt, deviceId: deviceId) }
}

/// The `rpc('push_records', { items })` parameter object.
public struct SyncPushParams: Codable, Hashable, Sendable {
    public var items: [SyncPushItem]

    public init(items: [SyncPushItem]) {
        self.items = items
    }
}

enum SyncWire {
    /// Postgres `bigint` arrives as a JSON number; accept a numeric string too.
    static func decodeInt64<K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) throws -> Int64 {
        if let value = try? container.decode(Int64.self, forKey: key) { return value }
        let text = try container.decode(String.self, forKey: key)
        guard let value = Int64(text) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "Expected an integer")
        }
        return value
    }
}
