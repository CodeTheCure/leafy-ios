import Foundation
import LeafyCore
import LeafySync
import OSLog

/// Push then pull, exactly as docs/SYNC.md §4 describes:
/// - push `store.pendingRecords` (up to 200, about 4 MB) → seal → `push_records`; returned rows were
///   accepted, the rest lost the race (the next pull brings the winner);
/// - pull `seq > cursor` in pages of up to 500, fewer while records are large → decrypt (failures are skipped and logged, never applied)
///   → `store.applyRemote` (last-writer-wins) → persist `cursor = max(seq)`.
@MainActor
final class SyncEngine {
    /// Who is syncing, with which key, from which install.
    struct Session: Equatable {
        let userId: String
        let dataKey: SyncDataKey
        let deviceId: String
    }

    struct Report: Equatable {
        var pushed = 0
        var superseded = 0
        var pulled = 0
        var applied = 0
        /// Rows that failed to decrypt or validate (logged, never applied).
        var skipped = 0
        /// Rows in collections this build doesn't know.
        var ignored = 0
    }

    /// Safety valves so a run always ends (the next run continues where this one stopped).
    static let maxPushedRecords = 10_000
    static let maxPulledRows = 100_000

    private let store: LeafyStore
    private let remote: SyncRemote
    private let defaults: SyncDefaults
    private let secrets: SyncSecretsBridge?
    private let log = Logger(subsystem: "org.codethecure.leafy", category: "sync")

    private let appVersion: String

    nonisolated static var currentAppVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }

    init(store: LeafyStore, remote: SyncRemote, defaults: SyncDefaults, secrets: SyncSecretsBridge?,
         appVersion: String = SyncEngine.currentAppVersion) {
        self.appVersion = appVersion
        self.store = store
        self.remote = remote
        self.defaults = defaults
        self.secrets = secrets
    }

    /// Secrets are pushed after the pull, so this device never sends a key over a newer one it
    /// hasn't seen. `isCurrent` is asked after every wait: when the account changes or signs out,
    /// the run stops before it touches the store or the server again.
    func run(_ session: Session, isCurrent: @escaping @MainActor () -> Bool = { true }) async throws -> Report {
        var report = Report()
        let check: @MainActor () throws -> Void = { if !isCurrent() { throw CancellationError() } }
        try check()
        try await push(session, check: check, into: &report)
        try await pull(session, check: check, into: &report)
        try await pushSecrets(session, check: check, into: &report)
        return report
    }

    // MARK: - Push

    private func push(_ session: Session, check: @MainActor () throws -> Void, into report: inout Report) async throws {
        let cipher = SyncRecordCipher(userId: session.userId, dataKey: session.dataKey)
        var limit = LeafySync.pushBatchSize
        var handled: [String: Int64] = [:]
        while handled.count < Self.maxPushedRecords {
            let pending = store.pendingRecords(limit: limit, maxBytes: LeafySync.pushBatchBytes)
            // Nothing left, or only what was already sent and couldn't be marked as done.
            guard pending.contains(where: { handled[$0.id] != $0.modifiedAt }) else { break }
            let sealed = await Self.seal(pending.map(SyncPlainRecord.init(pending:)), with: cipher)
            try check()
            if !sealed.failed.isEmpty {
                // Can't be stored by the server (bad id, too large): keep them on this device only.
                log.error("Keeping \(sealed.failed.count) record(s) local: they can't be synced")
                let failed = Set(sealed.failed)
                store.markSuperseded(Self.versions(of: pending.filter { failed.contains($0.id) }))
            }
            let returned: [SyncRecordRow]
            do {
                returned = sealed.items.isEmpty ? [] : try await remote.push(sealed.items)
            } catch SyncRemoteError.tooLarge where pending.count > 1 {
                try check()
                limit = pending.count / 2
                continue
            }
            try check()
            handled.merge(Self.versions(of: pending)) { $1 }
            let outcome = SyncPushOutcome(sent: sealed.items, returned: returned)
            store.markPushed(outcome.accepted)
            let lost = Set(outcome.superseded)
            store.markSuperseded(Self.versions(of: pending.filter { lost.contains($0.id) }))
            report.pushed += outcome.accepted.count
            report.superseded += outcome.superseded.count
        }
    }

    private static func versions(of records: [PendingRecord]) -> [String: Int64] {
        Dictionary(records.map { ($0.id, $0.modifiedAt) }, uniquingKeysWith: max)
    }

    private func pushSecrets(_ session: Session, check: @MainActor () throws -> Void, into report: inout Report) async throws {
        guard let secrets else { return }
        let records = secrets.pendingRecords(userId: session.userId, deviceId: session.deviceId)
        guard !records.isEmpty else { return }
        let sealed = await Self.seal(records, with: SyncRecordCipher(userId: session.userId, dataKey: session.dataKey))
        try check()
        guard !sealed.items.isEmpty else { return }
        let returned = try await remote.push(sealed.items)
        try check()
        let outcome = SyncPushOutcome(sent: sealed.items, returned: returned)
        secrets.didPush(records, outcome: outcome, userId: session.userId)
        report.pushed += outcome.accepted.count
        report.superseded += outcome.superseded.count
    }

    // MARK: - Pull

    private func pull(_ session: Session, check: @MainActor () throws -> Void, into report: inout Report) async throws {
        let cipher = SyncRecordCipher(userId: session.userId, dataKey: session.dataKey)
        var cursor = startingCursor(for: session.userId)
        var size = SyncPageSize()
        let start = report.pulled
        while report.pulled - start < Self.maxPulledRows {
            let rows: [SyncRecordRow]
            do {
                rows = try await remote.pull(userId: session.userId, after: cursor, limit: size.rows)
            } catch SyncRemoteError.tooLarge {
                try check()
                guard let smaller = size.smaller else { throw SyncRemoteError.tooLarge }
                size = smaller
                continue
            }
            try check()
            guard !rows.isEmpty else { break }
            let opened = await Self.open(rows, with: cipher)
            try check()
            report.pulled += rows.count
            report.skipped += opened.skipped.count
            report.ignored += opened.ignored.count
            let secretRecords = opened.records.filter { $0.collection == .secrets }
            let storeRecords = opened.records.filter { $0.collection != .secrets }.map(RemoteRecord.init(plain:))
            // Throws when the page can't be saved: the cursor stays and the page is asked for again.
            let applied = try store.applyRemoteRows(storeRecords)
            report.applied += applied.applied
            let keys = secrets?.applyRemote(secretRecords, userId: session.userId)
            report.applied += keys?.applied ?? 0
            if secrets?.isSharing == false { noteSkippedSecrets(rows, userId: session.userId) }
            let unread = Set(opened.skipped + opened.ignored + applied.unreadable + (keys?.unreadable ?? []))
            noteSkipped(rows.filter { unread.contains($0.id) }, userId: session.userId)
            cursor = SyncBatching.nextCursor(current: cursor, rows: rows)
            defaults.setCursor(cursor, for: session.userId)
            guard SyncBatching.hasMorePages(lastPageCount: rows.count, pageSize: size.rows) else { break }
            size = size.next(after: rows)
        }
    }

    /// Goes back for rows passed over earlier: unreadable ones once per app version, AI keys once
    /// sharing is on.
    private func startingCursor(for userId: String) -> Int64 {
        var cursor = defaults.cursor(for: userId)
        if let skipped = defaults.skippedRows(for: userId), skipped.appVersion != appVersion {
            cursor = min(cursor, skipped.lowestSeq - 1)
            defaults.setCursor(cursor, for: userId)
            defaults.setSkippedRows(nil, for: userId)
        }
        if secrets?.isSharing == true, let seq = defaults.skippedSecretsSeq(for: userId) {
            cursor = min(cursor, seq - 1)
            defaults.setCursor(cursor, for: userId)
            defaults.setSkippedSecretsSeq(nil, for: userId)
        }
        return cursor
    }

    private func noteSkipped(_ rows: [SyncRecordRow], userId: String) {
        guard let lowest = rows.map(\.seq).min() else { return }
        let earlier = defaults.skippedRows(for: userId)?.lowestSeq ?? lowest
        defaults.setSkippedRows(SyncSkippedRows(lowestSeq: min(lowest, earlier), appVersion: appVersion), for: userId)
    }

    private func noteSkippedSecrets(_ rows: [SyncRecordRow], userId: String) {
        let secretSeqs = rows.filter { $0.collection == SyncCollection.secrets.rawValue }.map(\.seq)
        guard let lowest = secretSeqs.min() else { return }
        let earlier = defaults.skippedSecretsSeq(for: userId) ?? lowest
        defaults.setSkippedSecretsSeq(min(lowest, earlier), for: userId)
    }

    // MARK: - Crypto off the main actor

    private struct Sealed: Sendable {
        var items: [SyncPushItem] = []
        var failed: [String] = []
    }

    private struct Opened: Sendable {
        var records: [SyncPlainRecord] = []
        var skipped: [String] = []
        var ignored: [String] = []
    }

    private static func seal(_ records: [SyncPlainRecord], with cipher: SyncRecordCipher) async -> Sealed {
        await Task.detached(priority: .utility) {
            var result = Sealed()
            for record in records {
                do {
                    result.items.append(try cipher.seal(record))
                } catch {
                    result.failed.append(record.id)
                }
            }
            return result
        }.value
    }

    private static func open(_ rows: [SyncRecordRow], with cipher: SyncRecordCipher) async -> Opened {
        let log = Logger(subsystem: "org.codethecure.leafy", category: "sync")
        return await Task.detached(priority: .utility) {
            var result = Opened()
            for row in rows {
                do {
                    result.records.append(try cipher.open(row))
                } catch let error as SyncRecordError where error.isIgnorable {
                    result.ignored.append(row.id)
                } catch {
                    result.skipped.append(row.id)
                    log.error("Skipped synced row \(row.id, privacy: .private) (\(row.collection, privacy: .public)): \(error.localizedDescription, privacy: .public)")
                }
            }
            return result
        }.value
    }
}

extension SyncPlainRecord {
    /// Defensive: a pending row whose JSON is exactly `{}` is always sent as a tombstone, even if its
    /// flag says otherwise — real records always carry an `id`, so `{}` can only mean "deleted".
    init(pending: PendingRecord) {
        let isTombstone = pending.deleted || pending.json == RecordCodec.emptyObject
        self.init(id: pending.id, collection: pending.collection,
                  json: isTombstone ? RecordCodec.emptyObject : pending.json, modifiedAt: pending.modifiedAt,
                  deviceId: pending.deviceId, deleted: isTombstone)
    }
}

extension RemoteRecord {
    init(plain: SyncPlainRecord) {
        self.init(id: plain.id, collection: plain.collection, json: plain.json, modifiedAt: plain.modifiedAt,
                  deviceId: plain.deviceId, deleted: plain.deleted)
    }
}
