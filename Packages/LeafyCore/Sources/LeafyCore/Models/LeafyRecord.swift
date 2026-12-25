import Foundation

/// Sync collections (docs/SYNC.md §5). Raw values are the wire names; unknown collections are ignored.
public enum SyncCollection: String, CaseIterable, Codable, Hashable, Sendable {
    case history
    case notes
    case facts
    case dictionary
    case reminders
    case chats
    case documents
    case medications
    case doseLogs = "dose_logs"
    case symptomLogs = "symptom_logs"
    case appointments
    case secrets
    case profile

    /// Collections Leafy keeps in its local record store (secrets live in the Keychain instead).
    public static let stored: [SyncCollection] = allCases.filter { $0 != .secrets }
}

/// One synced item. Every record type is a plain value; the store keeps the raw JSON beside it so
/// fields this version doesn't know about survive a round-trip (see `RecordCodec`).
public protocol LeafyRecord: Codable, Hashable, Identifiable, Sendable where ID == String {
    static var collection: SyncCollection { get }
    /// Keys written as JSON `null` when the Swift value is nil (desktop declares them `T | null`).
    static var nullableKeys: Set<String> { get }
    /// Optional keys that are omitted when nil (desktop declares them `key?: T`).
    static var optionalKeys: Set<String> { get }
    var id: String { get }
}

public extension LeafyRecord {
    static var nullableKeys: Set<String> { [] }
    static var optionalKeys: Set<String> { [] }
}

/// A string-backed enum that keeps values it doesn't recognise (newer desktop builds may add some).
public protocol OpenStringEnum: RawRepresentable, Codable, Hashable, Sendable, CustomStringConvertible,
    ExpressibleByStringLiteral where RawValue == String {
    init(rawValue: String)
}

public extension OpenStringEnum {
    init(stringLiteral value: String) { self.init(rawValue: value) }
    var description: String { rawValue }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(rawValue: try container.decode(String.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Encodes and decodes records while preserving unknown fields.
public enum RecordCodec {
    public enum CodecError: Error, Equatable {
        case notAnObject
        case tooLarge(bytes: Int)
    }

    /// Max plaintext per synced record (docs/SYNC.md §4). Larger items stay local-only.
    public static let maxSyncedBytes = 1_500_000

    public static func decode<T: LeafyRecord>(_ type: T.Type, from data: Data) throws -> T {
        try LeafyJSON.decoder().decode(T.self, from: data)
    }

    /// JSON for `value`, keeping every key from `previous` that this type doesn't own.
    /// Nested objects are merged the same way, so unknown nested keys survive too.
    public static func encode<T: LeafyRecord>(_ value: T, preserving previous: Data?) throws -> Data {
        let fresh = try LeafyJSON.encoder().encode(value)
        guard let freshObject = try JSONSerialization.jsonObject(with: fresh) as? [String: Any] else {
            throw CodecError.notAnObject
        }
        var merged: [String: Any] = [:]
        if let previous, let previousObject = try? JSONSerialization.jsonObject(with: previous) as? [String: Any] {
            merged = previousObject
        }
        for key in T.nullableKeys.union(T.optionalKeys) {
            merged.removeValue(forKey: key)
        }
        for (key, newValue) in freshObject {
            merged[key] = mergeValue(old: merged[key], new: newValue)
        }
        for key in T.nullableKeys where freshObject[key] == nil {
            merged[key] = NSNull()
        }
        return try JSONSerialization.data(withJSONObject: merged, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    private static func mergeValue(old: Any?, new: Any) -> Any {
        if let oldList = old as? [[String: Any]], let newList = new as? [[String: Any]] {
            return mergeList(old: oldList, new: newList)
        }
        guard let oldObject = old as? [String: Any], let newObject = new as? [String: Any] else { return new }
        var result = oldObject
        for (key, value) in newObject {
            result[key] = mergeValue(old: oldObject[key], new: value)
        }
        return result
    }

    /// Lists follow the new order and membership; an element keeps the unknown fields of the old
    /// element with the same `id` (chat messages, citations).
    private static func mergeList(old: [[String: Any]], new: [[String: Any]]) -> [Any] {
        var unused = old
        return new.map { element -> Any in
            guard let id = element["id"] as? String,
                  let index = unused.firstIndex(where: { $0["id"] as? String == id }) else { return element }
            return mergeValue(old: unused.remove(at: index), new: element)
        }
    }

    /// The top-level keys of a JSON object, or nil when `data` isn't an object.
    public static func object(from data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// `{}` — the plaintext of a tombstone.
    public static let emptyObject = Data("{}".utf8)
}
