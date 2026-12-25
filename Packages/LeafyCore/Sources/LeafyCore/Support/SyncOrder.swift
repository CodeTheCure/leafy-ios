import Foundation

/// A record's version for last-writer-wins: the editing device's clock (epoch ms) and its id.
public struct RecordVersion: Hashable, Sendable, Comparable {
    public var modifiedAt: Int64
    public var deviceId: String

    public init(modifiedAt: Int64, deviceId: String) {
        self.modifiedAt = modifiedAt
        self.deviceId = deviceId
    }

    /// Newer `modifiedAt` wins; a tie goes to the larger `deviceId` (byte order, like the server's
    /// `excluded.device_id > r.device_id`).
    public static func < (lhs: RecordVersion, rhs: RecordVersion) -> Bool {
        if lhs.modifiedAt != rhs.modifiedAt { return lhs.modifiedAt < rhs.modifiedAt }
        return Array(lhs.deviceId.utf8).lexicographicallyPrecedes(Array(rhs.deviceId.utf8))
    }
}

public enum SyncOrder {
    /// Whether an incoming version should replace the local one (docs/SYNC.md §4).
    /// Equal versions don't replace (the row is already applied).
    public static func remoteWins(_ remote: RecordVersion, over local: RecordVersion?) -> Bool {
        guard let local else { return true }
        return local < remote
    }

    /// A new local edit's timestamp: now, but always after the version it replaces so a device
    /// with a slow clock still overwrites what it just showed the person.
    public static func nextLocalMillis(now: Date, previous: Int64?) -> Int64 {
        max(LeafyDates.epochMillis(now), (previous ?? 0) + 1)
    }

    /// A random per-install device id: 32 lowercase hex characters.
    public static func makeDeviceId() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }
}
