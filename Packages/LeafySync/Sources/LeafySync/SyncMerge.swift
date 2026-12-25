import Foundation
import LeafyCore

/// Push batching and the pull cursor (docs/SYNC.md §4).
public enum SyncBatching {
    /// Splits `items` into consecutive batches of at most `size` (push ≤ 200 per call).
    public static func batches<T>(_ items: [T], size: Int = LeafySync.pushBatchSize) -> [[T]] {
        precondition(size > 0, "Batch size must be positive")
        return stride(from: 0, to: items.count, by: size).map { Array(items[$0..<min($0 + size, items.count)]) }
    }

    /// `cursor = max(seq)` over everything seen, never moving backwards.
    public static func nextCursor(current: Int64, rows: [SyncRecordRow]) -> Int64 {
        rows.reduce(current) { max($0, $1.seq) }
    }

    /// Keep paging while the server returned a full page; an empty or short page means we're caught up.
    public static func hasMorePages(lastPageCount: Int, pageSize: Int = LeafySync.pullPageSize) -> Bool {
        lastPageCount >= pageSize
    }
}

/// How many rows to ask for next. A page that is too large is asked for again with fewer rows, and
/// pages grow back once the records are small.
public struct SyncPageSize: Equatable, Sendable {
    /// This many of the largest records the server stores fit in `LeafySync.maxPageBytes`.
    static let small = 5
    /// Pages this light (ciphertext characters) mean the records are small again.
    static let lightCharacters = 500_000
    static let growth = 10

    public let rows: Int

    public init(rows: Int = LeafySync.pullPageSize) {
        self.rows = rows
    }

    /// The size to try after a page that was too large, or nil when it was a single row.
    public var smaller: SyncPageSize? {
        guard rows > 1 else { return nil }
        return SyncPageSize(rows: rows > Self.small ? Self.small : 1)
    }

    /// The size for the page after `page`.
    public func next(after page: [SyncRecordRow]) -> SyncPageSize {
        let characters = page.reduce(0) { $0 + $1.ct.utf8.count }
        guard characters <= Self.lightCharacters else { return self }
        return SyncPageSize(rows: min(rows * Self.growth, LeafySync.pullPageSize))
    }
}

/// What a `push_records` call did: returned rows were written; the rest lost the race to a newer
/// server copy (the next pull brings the winner).
public struct SyncPushOutcome: Equatable, Sendable {
    /// id → the `modified_at` that was accepted (what the store compares before clearing "pending").
    public var accepted: [String: Int64]
    public var superseded: [String]

    public init(accepted: [String: Int64], superseded: [String]) {
        self.accepted = accepted
        self.superseded = superseded
    }

    public init(sent: [SyncPushItem], returned: [SyncRecordRow]) {
        let returnedIds = Set(returned.map(\.id))
        var accepted: [String: Int64] = [:]
        var superseded: [String] = []
        for item in sent {
            if returnedIds.contains(item.id) {
                accepted[item.id] = item.modifiedAt
            } else {
                superseded.append(item.id)
            }
        }
        self.init(accepted: accepted, superseded: superseded)
    }
}

public enum SyncMergeDecision: Equatable, Sendable {
    case applyRemote
    case keepLocal
    /// A collection this build doesn't know: ignored (docs/SYNC.md §5).
    case ignore
}

/// Last-writer-wins, identical on the client and in `push_records`.
public enum SyncMerge {
    /// Whether a pulled row should replace the local copy (`SyncOrder.remoteWins`).
    public static func decide(remoteCollection: String, remote: RecordVersion, local: RecordVersion?) -> SyncMergeDecision {
        guard SyncCollection(rawValue: remoteCollection) != nil else { return .ignore }
        return SyncOrder.remoteWins(remote, over: local) ? .applyRemote : .keepLocal
    }

    /// The server's conflict rule: write when there is no row yet, or when the collection matches and the
    /// incoming version is newer (tie → larger `device_id`).
    public static func serverAccepts(incoming: RecordVersion, incomingCollection: String,
                                     existing: (version: RecordVersion, collection: String)?) -> Bool {
        guard let existing else { return true }
        guard existing.collection == incomingCollection else { return false }
        return existing.version < incoming
    }

    /// Keeps only the newest copy of each id (e.g. when merging rows from several pages).
    public static func newestPerId(_ records: [SyncPlainRecord]) -> [SyncPlainRecord] {
        var newest: [String: SyncPlainRecord] = [:]
        var order: [String] = []
        for record in records {
            if let current = newest[record.id] {
                if current.version < record.version { newest[record.id] = record }
            } else {
                newest[record.id] = record
                order.append(record.id)
            }
        }
        return order.compactMap { newest[$0] }
    }
}
