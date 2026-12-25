import Foundation
import LeafyCore
import OSLog
import SwiftData

/// What changed in the store, and whether it came from this device or from sync.
struct StoreChange: Sendable {
    enum Origin: Sendable { case local, remote, wipe }
    var collections: Set<SyncCollection>
    var origin: Origin
}

/// A row waiting to be pushed (plaintext; `LeafySync` seals it).
struct PendingRecord: Sendable, Hashable {
    var id: String
    var collection: SyncCollection
    var json: Data
    var modifiedAt: Int64
    var deviceId: String
    var deleted: Bool
}

/// A decrypted row from the server.
struct RemoteRecord: Sendable, Hashable {
    var id: String
    var collection: SyncCollection
    var json: Data
    var modifiedAt: Int64
    var deviceId: String
    var deleted: Bool
}

/// The one place Leafy reads and writes the person's data. Observable typed snapshots for the UI;
/// SwiftData (`StoredRecord`) underneath with the raw JSON preserved; a change feed for sync,
/// notifications and widgets. Main-actor only.
@MainActor
@Observable
final class LeafyStore {
    static let shared: LeafyStore = {
        KeychainStore.removeLeftovers(storeURL: fileURL)
        return LeafyStore()
    }()
    static var fileURL: URL { AppGroup.containerURL.appendingPathComponent("Leafy.store") }

    private(set) var notes: [Note] = []
    private(set) var facts: [Fact] = []
    private(set) var dictionary: [DictionaryEntry] = []
    private(set) var reminders: [Reminder] = []
    private(set) var chats: [ChatSession] = []
    private(set) var documents: [LeafyDocument] = []
    private(set) var medications: [Medication] = []
    private(set) var doseLogs: [DoseLog] = []
    private(set) var symptomLogs: [SymptomLog] = []
    private(set) var appointments: [Appointment] = []
    private(set) var history: [HistoryItem] = []
    private(set) var profile: Profile?
    /// Bumps on every change; handy for `onChange` in views.
    private(set) var revision = 0
    /// Last persistence problem, in plain words (nil when fine).
    private(set) var lastError: String?

    /// False while the saved data can't be opened. Nothing is written then (it would vanish on quit)
    /// and sync stays off; `reopenIfNeeded` tries again.
    private(set) var isAvailable = false

    @ObservationIgnored private var context: ModelContext
    @ObservationIgnored private let storage: Storage
    @ObservationIgnored let deviceId: String
    @ObservationIgnored private var observers: [(StoreChange) -> Void] = []
    /// Told about every failed write, in plain words, so no screen can look as if it worked.
    @ObservationIgnored var onFailure: ((String) -> Void)?
    /// Tests make a save fail here; nothing else sets it.
    @ObservationIgnored var willSave: () throws -> Void = {}
    @ObservationIgnored private let log = Logger(subsystem: "org.codethecure.leafy", category: "store")

    static let deviceIdKey = "leafy.deviceId"

    enum Storage: Equatable {
        case memory
        case file(URL)
    }

    convenience init(inMemory: Bool = false) {
        self.init(storage: inMemory ? .memory : .file(Self.fileURL))
    }

    init(storage: Storage) {
        self.storage = storage
        let defaults = UserDefaults.standard
        if storage == .memory {
            deviceId = SyncOrder.makeDeviceId()
        } else if let existing = defaults.string(forKey: Self.deviceIdKey) {
            deviceId = existing
        } else {
            let fresh = SyncOrder.makeDeviceId()
            defaults.set(fresh, forKey: Self.deviceIdKey)
            deviceId = fresh
        }
        do {
            context = try Self.open(storage)
            isAvailable = true
        } catch {
            log.error("The saved data can't be opened: \(error.localizedDescription, privacy: .public)")
            context = Self.emptyContext()
        }
        reloadAll()
    }

    private static func open(_ storage: Storage) throws -> ModelContext {
        let schema = Schema([StoredRecord.self])
        let configuration: ModelConfiguration
        switch storage {
        case .memory: configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        case .file(let url): configuration = ModelConfiguration(schema: schema, url: url)
        }
        let context = ModelContext(try ModelContainer(for: schema, configurations: [configuration]))
        context.autosaveEnabled = false
        if case .file(let url) = storage { protect(url) }
        return context
    }

    /// Encrypted until the first unlock after a restart. Stronger protection would break reminders,
    /// widgets and background sync while the phone is locked.
    private static func protect(_ url: URL) {
        let folder = url.deletingLastPathComponent()
        let name = url.lastPathComponent
        let files = [name, "\(name)-wal", "\(name)-shm", ".\(url.deletingPathExtension().lastPathComponent)_SUPPORT"]
        for file in files {
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                                   ofItemAtPath: folder.appendingPathComponent(file).path)
        }
    }

    /// A stand-in while the real data can't be opened. Only ever read, never written to.
    private static func emptyContext() -> ModelContext {
        do {
            return try open(.memory)
        } catch {
            fatalError("SwiftData can't create an empty in-memory store: \(error)")
        }
    }

    /// Tries again after a failed start (the phone may have been locked since it restarted).
    /// Returns true when the data has just become available.
    @discardableResult
    func reopenIfNeeded() -> Bool {
        guard !isAvailable, let reopened = try? Self.open(storage) else { return false }
        context = reopened
        isAvailable = true
        lastError = nil
        reloadAll()
        return true
    }

    // MARK: - Observing

    /// Called after every change (on the main actor).
    func addObserver(_ observer: @escaping (StoreChange) -> Void) {
        observers.append(observer)
    }

    private func notify(_ collections: Set<SyncCollection>, origin: StoreChange.Origin) {
        revision += 1
        let change = StoreChange(collections: collections, origin: origin)
        observers.forEach { $0(change) }
    }

    // MARK: - Typed access

    func items<T: LeafyRecord>(_ type: T.Type) -> [T] {
        switch T.collection {
        case .notes: return notes as? [T] ?? []
        case .facts: return facts as? [T] ?? []
        case .dictionary: return dictionary as? [T] ?? []
        case .reminders: return reminders as? [T] ?? []
        case .chats: return chats as? [T] ?? []
        case .documents: return documents as? [T] ?? []
        case .medications: return medications as? [T] ?? []
        case .doseLogs: return doseLogs as? [T] ?? []
        case .symptomLogs: return symptomLogs as? [T] ?? []
        case .appointments: return appointments as? [T] ?? []
        case .history: return history as? [T] ?? []
        case .profile: return (profile.map { [$0] } ?? []) as? [T] ?? []
        case .secrets: return []
        }
    }

    func item<T: LeafyRecord>(_ type: T.Type, id: String) -> T? {
        items(type).first { $0.id == id }
    }

    // MARK: - Local edits

    /// Inserts or updates an item. Unknown fields from earlier versions of the record are kept.
    /// Returns false (and calls `onFailure`) when it could not be saved.
    @discardableResult
    func save<T: LeafyRecord>(_ item: T) -> Bool {
        let isSaved = write("save that") { try upsert(item) }
        guard isSaved else { return false }
        replaceInMemory(item)
        notify([T.collection], origin: .local)
        return true
    }

    /// Saves several items with one write and one change notification: all of them, or none.
    @discardableResult
    func saveAll<T: LeafyRecord>(_ items: [T]) -> Bool {
        guard !items.isEmpty else { return true }
        guard write("save that", { try items.forEach(upsert) }) else { return false }
        reload(T.collection)
        notify([T.collection], origin: .local)
        return true
    }

    /// Deletes by tombstone (`deleted = true`, `{}`) so every synced device learns about it.
    @discardableResult
    func delete<T: LeafyRecord>(_ item: T) -> Bool {
        delete(T.self, id: item.id)
    }

    @discardableResult
    func delete<T: LeafyRecord>(_ type: T.Type, id: String) -> Bool {
        let isDeleted = write("delete that") {
            guard let existing = try fetchRecord(id: id) else { return }
            existing.json = RecordCodec.emptyObject
            existing.isTombstone = true
            existing.modifiedAt = SyncOrder.nextLocalMillis(now: Date(), previous: existing.modifiedAt)
            existing.deviceId = deviceId
            existing.pendingPush = true
            existing.localOnly = false
        }
        guard isDeleted else { return false }
        reload(T.collection)
        notify([T.collection], origin: .local)
        return true
    }

    /// The person's name (synced `profile` record).
    @discardableResult
    func setName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var next = profile ?? Profile(name: trimmed)
        next.name = trimmed
        next.updatedAt = Date()
        return save(next)
    }

    /// Forgets history older than `days` on this iPhone only (privacy retention setting). It leaves no
    /// tombstone: this phone's setting must never erase history on the person's other devices.
    func pruneHistory(olderThanDays days: Int, now: Date = Date()) {
        guard days > 0 else { return }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        let old = history.filter { $0.createdAt < cutoff }
        guard !old.isEmpty else { return }
        let isPruned = write("clear old history") {
            for item in old {
                if let existing = try fetchRecord(id: item.id) { context.delete(existing) }
            }
        }
        guard isPruned else { return }
        reload(.history)
        notify([.history], origin: .remote)
    }

    // MARK: - Sync support

    /// Items kept on this iPhone only: too large, or longer than the Mac can store.
    var localOnlyCount: Int {
        let descriptor = FetchDescriptor<StoredRecord>(predicate: #Predicate { $0.localOnly == true && $0.isTombstone == false })
        return (try? context.fetchCount(descriptor)) ?? 0
    }

    /// Whether there is anything of the person's on this iPhone.
    var hasRecords: Bool {
        let descriptor = FetchDescriptor<StoredRecord>(predicate: #Predicate { $0.isTombstone == false })
        return ((try? context.fetchCount(descriptor)) ?? 1) > 0
    }

    /// Drops deletions that were never wanted anywhere else (before this data joins another account).
    @discardableResult
    func discardTombstones() -> Bool {
        write("prepare sync") {
            let descriptor = FetchDescriptor<StoredRecord>(predicate: #Predicate { $0.isTombstone == true })
            try context.fetch(descriptor).forEach(context.delete)
        }
    }

    /// Local changes not yet accepted by the server (oldest first), excluding local-only items.
    /// Stops before the one that would pass `maxBytes`, so at most a few large items are in memory at
    /// once; the first is always included.
    func pendingRecords(limit: Int = 200, maxBytes: Int = .max) -> [PendingRecord] {
        var pending: [PendingRecord] = []
        var bytes = 0
        for offset in stride(from: 0, to: limit, by: Self.pendingChunk) {
            let rows = pendingRows(offset: offset, limit: min(Self.pendingChunk, limit - offset))
            for row in rows {
                guard let collection = SyncCollection(rawValue: row.collection) else { continue }
                let json = row.json
                bytes += json.count
                if !pending.isEmpty, bytes > maxBytes { return pending }
                pending.append(PendingRecord(id: row.id, collection: collection, json: json, modifiedAt: row.modifiedAt,
                                             deviceId: row.deviceId, deleted: row.isTombstone))
            }
            if rows.count < Self.pendingChunk { break }
        }
        return pending
    }

    private static let pendingChunk = 20

    private func pendingRows(offset: Int, limit: Int) -> [StoredRecord] {
        var descriptor = FetchDescriptor<StoredRecord>(
            predicate: #Predicate { $0.pendingPush == true && $0.localOnly == false },
            sortBy: [SortDescriptor(\.modifiedAt), SortDescriptor(\.id)])
        descriptor.fetchOffset = offset
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }

    var pendingCount: Int {
        let descriptor = FetchDescriptor<StoredRecord>(predicate: #Predicate { $0.pendingPush == true && $0.localOnly == false })
        return (try? context.fetchCount(descriptor)) ?? 0
    }

    /// Clears the pending flag for rows the server accepted — unless they were edited again meanwhile.
    func markPushed(_ accepted: [String: Int64]) {
        guard !accepted.isEmpty else { return }
        for (id, modifiedAt) in accepted {
            guard let row = try? fetchRecord(id: id), row.modifiedAt == modifiedAt else { continue }
            row.pendingPush = false
        }
        saveBookkeeping()
    }

    /// Rows that lost the server race (id → the version that lost): stop pushing them; the next pull
    /// brings the winner. An edit made in the meantime is newer than the loser and is still sent.
    func markSuperseded(_ lost: [String: Int64]) {
        guard !lost.isEmpty else { return }
        markPushed(lost)
    }

    /// Queue every local row for upload (first sync into an account, or after a key change).
    @discardableResult
    func markAllPending() -> Bool {
        write("prepare sync") {
            for row in try context.fetch(FetchDescriptor<StoredRecord>()) { row.pendingPush = !row.localOnly }
        }
    }

    func version(id: String) -> RecordVersion? {
        guard let row = try? fetchRecord(id: id) else { return nil }
        return RecordVersion(modifiedAt: row.modifiedAt, deviceId: row.deviceId)
    }

    /// What applying a page of server rows did.
    struct RemoteApply: Equatable {
        var applied = 0
        /// Rows this build could not read; the engine asks for them again after an app update.
        var unreadable: [String] = []
    }

    /// Applies decrypted server rows with last-writer-wins. Rows that are older, belong to a different
    /// collection than the local copy, or don't decode as their collection are skipped (never crash,
    /// never overwrite). Returns how many rows were applied. Throws when nothing could be saved, so the
    /// caller asks the server for the same rows again instead of moving on without them.
    @discardableResult
    func applyRemote(_ records: [RemoteRecord]) throws -> Int {
        try applyRemoteRows(records).applied
    }

    func applyRemoteRows(_ records: [RemoteRecord]) throws -> RemoteApply {
        guard isAvailable else { throw StoreError.unavailable }
        var written: [SyncCollection: [RemoteRecord]] = [:]
        var result = RemoteApply()
        do {
            for remote in records where remote.collection != .secrets {
                let existing = try fetchRecord(id: remote.id)
                if let existing, existing.collection != remote.collection.rawValue {
                    log.error("Skipped \(remote.id, privacy: .private): collection mismatch")
                    continue
                }
                let remoteVersion = RecordVersion(modifiedAt: remote.modifiedAt, deviceId: remote.deviceId)
                let localVersion = existing.map { RecordVersion(modifiedAt: $0.modifiedAt, deviceId: $0.deviceId) }
                guard SyncOrder.remoteWins(remoteVersion, over: localVersion) else { continue }
                if !remote.deleted, !Self.validates(remote.json, as: remote.collection) {
                    log.error("Skipped \(remote.id, privacy: .private): does not decode as \(remote.collection.rawValue, privacy: .public)")
                    result.unreadable.append(remote.id)
                    continue
                }
                write(remote, into: existing)
                written[remote.collection, default: []].append(remote)
                result.applied += 1
            }
            guard result.applied > 0 else { return result }
            try willSave()
            try context.save()
        } catch {
            context.rollback()
            log.error("Could not save synced changes: \(error.localizedDescription, privacy: .public)")
            throw error
        }
        written.forEach(show)
        notify(Set(written.keys), origin: .remote)
        return result
    }

    private func write(_ remote: RemoteRecord, into existing: StoredRecord?) {
        let json = remote.deleted ? RecordCodec.emptyObject : remote.json
        guard let existing else {
            context.insert(StoredRecord(id: remote.id, collection: remote.collection.rawValue, json: json,
                                        modifiedAt: remote.modifiedAt, deviceId: remote.deviceId,
                                        deleted: remote.deleted, pendingPush: false))
            return
        }
        existing.json = json
        existing.modifiedAt = remote.modifiedAt
        existing.deviceId = remote.deviceId
        existing.isTombstone = remote.deleted
        existing.pendingPush = false
        existing.localOnly = false
    }

    static func validates(_ json: Data, as collection: SyncCollection) -> Bool {
        do {
            switch collection {
            case .notes: _ = try RecordCodec.decode(Note.self, from: json)
            case .facts: _ = try RecordCodec.decode(Fact.self, from: json)
            case .dictionary: _ = try RecordCodec.decode(DictionaryEntry.self, from: json)
            case .reminders: _ = try RecordCodec.decode(Reminder.self, from: json)
            case .chats: _ = try RecordCodec.decode(ChatSession.self, from: json)
            case .documents: _ = try RecordCodec.decode(LeafyDocument.self, from: json)
            case .medications: _ = try RecordCodec.decode(Medication.self, from: json)
            case .doseLogs: _ = try RecordCodec.decode(DoseLog.self, from: json)
            case .symptomLogs: _ = try RecordCodec.decode(SymptomLog.self, from: json)
            case .appointments: _ = try RecordCodec.decode(Appointment.self, from: json)
            case .history: _ = try RecordCodec.decode(HistoryItem.self, from: json)
            case .profile: _ = try RecordCodec.decode(Profile.self, from: json)
            case .secrets: _ = try RecordCodec.decode(SecretRecord.self, from: json)
            }
            return true
        } catch {
            return false
        }
    }

    // MARK: - Privacy

    /// Everything (raw JSON, unknown fields included) as one pretty JSON document. Secrets excluded.
    func exportJSON(now: Date = Date()) throws -> Data {
        let rows = try context.fetch(FetchDescriptor<StoredRecord>(predicate: #Predicate { $0.isTombstone == false },
                                                                   sortBy: [SortDescriptor(\.id)]))
        var collections: [String: [Any]] = [:]
        for row in rows where row.collection != SyncCollection.secrets.rawValue {
            guard let object = try? JSONSerialization.jsonObject(with: row.json) else { continue }
            collections[row.collection, default: []].append(object)
        }
        let document: [String: Any] = [
            "app": "Leafy for iOS",
            "format": "rivertide-export",
            "version": 1,
            "exportedAt": LeafyDates.iso(now),
            "collections": collections,
        ]
        return try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    /// Removes every record from this device (not from other devices or the server).
    @discardableResult
    func wipeLocal() -> Bool {
        // Row by row: a batch delete takes effect at once and couldn't be rolled back.
        let isWiped = write("delete everything") {
            try context.fetch(FetchDescriptor<StoredRecord>()).forEach(context.delete)
        }
        reloadAll()
        guard isWiped else { return false }
        notify(Set(SyncCollection.stored), origin: .wipe)
        return true
    }

    // MARK: - Internals

    private func fetchRecord(id: String) throws -> StoredRecord? {
        var descriptor = FetchDescriptor<StoredRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    enum StoreError: Error { case unavailable }

    /// One write: all of it is saved, or none of it is.
    @discardableResult
    private func write(_ action: String, _ changes: () throws -> Void) -> Bool {
        do {
            guard isAvailable else { throw StoreError.unavailable }
            try changes()
            try willSave()
            try context.save()
            lastError = nil
            return true
        } catch {
            context.rollback()
            log.error("Could not \(action, privacy: .public): \(error.localizedDescription, privacy: .public)")
            let message = "Leafy couldn't \(action). Everything saved earlier is still here. Please try again."
            lastError = message
            onFailure?(message)
            return false
        }
    }

    /// Sync's own flags. It never clears or raises the message about the person's last save.
    private func saveBookkeeping() {
        do {
            try context.save()
        } catch {
            context.rollback()
            log.error("Could not update sync flags: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func upsert<T: LeafyRecord>(_ item: T) throws {
        precondition(T.collection != .secrets, "Secrets live in the Keychain, not the record store")
        let existing = try fetchRecord(id: item.id)
        let json = try RecordCodec.encode(item, preserving: existing?.isTombstone == false ? existing?.json : nil)
        let millis = SyncOrder.nextLocalMillis(now: Date(), previous: existing?.modifiedAt)
        let isLocalOnly = json.count > RecordCodec.maxSyncedBytes || !MacLimits.accepts(json, in: T.collection)
        guard let existing else {
            context.insert(StoredRecord(id: item.id, collection: T.collection.rawValue, json: json, modifiedAt: millis,
                                        deviceId: deviceId, localOnly: isLocalOnly))
            return
        }
        existing.collection = T.collection.rawValue
        existing.json = json
        existing.modifiedAt = millis
        existing.deviceId = deviceId
        existing.isTombstone = false
        existing.pendingPush = true
        existing.localOnly = isLocalOnly
    }

    func reloadAll() {
        SyncCollection.stored.forEach(reload)
        revision += 1
    }

    private func decodeAll<T: LeafyRecord>(_ type: T.Type) -> [T] {
        let raw = T.collection.rawValue
        let descriptor = FetchDescriptor<StoredRecord>(predicate: #Predicate { $0.collection == raw && $0.isTombstone == false })
        let rows = (try? context.fetch(descriptor)) ?? []
        return rows.compactMap { row in
            do {
                return try RecordCodec.decode(T.self, from: row.json)
            } catch {
                log.error("Skipped unreadable \(raw, privacy: .public) row: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
    }

    private func reload(_ collection: SyncCollection) {
        switch collection {
        case .notes: notes = Self.sorted(decodeAll(Note.self))
        case .facts: facts = Self.sorted(decodeAll(Fact.self))
        case .dictionary: dictionary = Self.sorted(decodeAll(DictionaryEntry.self))
        case .reminders: reminders = Self.sorted(decodeAll(Reminder.self))
        case .chats: chats = Self.sorted(decodeAll(ChatSession.self))
        case .documents: documents = Self.sorted(decodeAll(LeafyDocument.self))
        case .medications: medications = Self.sorted(decodeAll(Medication.self))
        case .doseLogs: doseLogs = Self.sorted(decodeAll(DoseLog.self))
        case .symptomLogs: symptomLogs = Self.sorted(decodeAll(SymptomLog.self))
        case .appointments: appointments = Self.sorted(decodeAll(Appointment.self))
        case .history: history = Self.sorted(decodeAll(HistoryItem.self))
        case .profile: profile = decodeAll(Profile.self).first
        case .secrets: break
        }
    }

    /// Puts rows just saved from the server into the lists on screen. Reading a whole collection back
    /// after every page would keep each large document in memory twice.
    private func show(_ collection: SyncCollection, _ rows: [RemoteRecord]) {
        switch collection {
        case .notes: notes = Self.sorted(Self.merge(rows, into: notes))
        case .facts: facts = Self.sorted(Self.merge(rows, into: facts))
        case .dictionary: dictionary = Self.sorted(Self.merge(rows, into: dictionary))
        case .reminders: reminders = Self.sorted(Self.merge(rows, into: reminders))
        case .chats: chats = Self.sorted(Self.merge(rows, into: chats))
        case .documents: documents = Self.sorted(Self.merge(rows, into: documents))
        case .medications: medications = Self.sorted(Self.merge(rows, into: medications))
        case .doseLogs: doseLogs = Self.sorted(Self.merge(rows, into: doseLogs))
        case .symptomLogs: symptomLogs = Self.sorted(Self.merge(rows, into: symptomLogs))
        case .appointments: appointments = Self.sorted(Self.merge(rows, into: appointments))
        case .history: history = Self.sorted(Self.merge(rows, into: history))
        case .profile: reload(.profile)
        case .secrets: break
        }
    }

    /// The last row for an id counts. The rows were checked before they were saved, so they decode.
    private static func merge<T: LeafyRecord>(_ rows: [RemoteRecord], into items: [T]) -> [T] {
        var changed = Set<String>()
        let latest = rows.reversed().filter { changed.insert($0.id).inserted }
        let fresh = latest.filter { !$0.deleted }.compactMap { try? RecordCodec.decode(T.self, from: $0.json) }
        return items.filter { !changed.contains($0.id) } + fresh
    }

    private func replaceInMemory<T: LeafyRecord>(_ item: T) {
        var list = items(T.self)
        if let index = list.firstIndex(where: { $0.id == item.id }) {
            list[index] = item
        } else {
            list.append(item)
        }
        switch T.collection {
        case .notes: notes = Self.sorted(list as? [Note] ?? notes)
        case .facts: facts = Self.sorted(list as? [Fact] ?? facts)
        case .dictionary: dictionary = Self.sorted(list as? [DictionaryEntry] ?? dictionary)
        case .reminders: reminders = Self.sorted(list as? [Reminder] ?? reminders)
        case .chats: chats = Self.sorted(list as? [ChatSession] ?? chats)
        case .documents: documents = Self.sorted(list as? [LeafyDocument] ?? documents)
        case .medications: medications = Self.sorted(list as? [Medication] ?? medications)
        case .doseLogs: doseLogs = Self.sorted(list as? [DoseLog] ?? doseLogs)
        case .symptomLogs: symptomLogs = Self.sorted(list as? [SymptomLog] ?? symptomLogs)
        case .appointments: appointments = Self.sorted(list as? [Appointment] ?? appointments)
        case .history: history = Self.sorted(list as? [HistoryItem] ?? history)
        case .profile: profile = item as? Profile
        case .secrets: break
        }
    }

    // Display order per collection.
    private static func sorted(_ items: [Note]) -> [Note] {
        items.sorted { ($0.pinned ? 1 : 0, $0.updatedAt) > ($1.pinned ? 1 : 0, $1.updatedAt) }
    }
    private static func sorted(_ items: [Fact]) -> [Fact] {
        items.sorted { ($0.pinned ? 1 : 0, $0.updatedAt) > ($1.pinned ? 1 : 0, $1.updatedAt) }
    }
    private static func sorted(_ items: [DictionaryEntry]) -> [DictionaryEntry] {
        items.sorted { $0.term.localizedCaseInsensitiveCompare($1.term) == .orderedAscending }
    }
    private static func sorted(_ items: [Reminder]) -> [Reminder] { items.sorted { $0.dueAt < $1.dueAt } }
    private static func sorted(_ items: [ChatSession]) -> [ChatSession] { items.sorted { $0.updatedAt > $1.updatedAt } }
    private static func sorted(_ items: [LeafyDocument]) -> [LeafyDocument] { items.sorted { $0.createdAt > $1.createdAt } }
    private static func sorted(_ items: [Medication]) -> [Medication] {
        items.sorted { ($0.active ? 0 : 1, $0.name.lowercased()) < ($1.active ? 0 : 1, $1.name.lowercased()) }
    }
    private static func sorted(_ items: [DoseLog]) -> [DoseLog] {
        items.sorted { ($0.takenAt ?? $0.scheduledFor ?? $0.createdAt) > ($1.takenAt ?? $1.scheduledFor ?? $1.createdAt) }
    }
    private static func sorted(_ items: [SymptomLog]) -> [SymptomLog] { items.sorted { $0.occurredAt > $1.occurredAt } }
    private static func sorted(_ items: [Appointment]) -> [Appointment] { items.sorted { $0.startsAt < $1.startsAt } }
    private static func sorted(_ items: [HistoryItem]) -> [HistoryItem] { items.sorted { $0.createdAt > $1.createdAt } }
}

// MARK: - Convenience queries used across screens

extension LeafyStore {
    var displayName: String { profile?.name ?? "" }

    var activeMedications: [Medication] { medications.filter(\.active) }

    var upcomingAppointments: [Appointment] {
        let now = Date()
        return appointments.filter { ($0.endsAt ?? $0.startsAt.addingTimeInterval(3600)) >= now }
    }

    var pendingReminders: [Reminder] { reminders.filter(\.isPending) }

    func symptoms(since date: Date) -> [SymptomLog] { symptomLogs.filter { $0.occurredAt >= date } }

    /// Doses on `day` matched against logs.
    func doses(on day: Date, now: Date = Date()) -> [ScheduledDose] {
        DoseSchedule.doses(on: day, medications: medications, logs: doseLogs, now: now)
    }

    /// Logs a dose (taken or skipped) for a scheduled time, or "now" when unscheduled. Nil when it
    /// could not be saved: never tell someone a dose is logged when it isn't.
    @discardableResult
    func logDose(medicationId: String, scheduledFor: Date?, status: DoseStatus = .taken, note: String = "",
                 at date: Date = Date()) -> DoseLog? {
        let log = DoseLog(medicationId: medicationId, scheduledFor: scheduledFor,
                          takenAt: status == .taken ? date : nil, status: status, note: note, createdAt: date)
        return save(log) ? log : nil
    }
}
