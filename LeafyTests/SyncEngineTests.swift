import Foundation
@testable import Leafy
import LeafyCore
import LeafySync
import Testing

// MARK: - Fakes

/// In-memory stand-in for Supabase: one account, the same last-writer-wins rule as `push_records`
/// (newer `modified_at`, tie → larger `device_id`, same collection), a strictly increasing `seq`.
final class SyncFakeServer: SyncRemote {
    /// Who the server thinks is signed in (row level security).
    var currentUser = SyncTestDevice.userId
    private var records: [String: [String: SyncRecordRow]] = [:]
    private var vaults: [String: SyncKeyVaultRow] = [:]
    private(set) var pushCalls: [[SyncPushItem]] = []
    private(set) var pullCursors: [Int64] = []
    private(set) var pullLimits: [Int] = []
    /// Requests and pages over these are refused as too large.
    var maxPushItems = Int.max
    private var maxPageCharacters = Int.max
    private var seq: Int64 = 0
    /// The next vault write is stored, but the reply never arrives.
    var losesNextVaultReply = false
    /// The next vault write never reaches the server.
    var dropsNextVaultWrite = false
    var isUnreachable = false
    var onPull: (@MainActor () -> Void)?
    var onDeleteAccount: (() throws -> Void)?

    struct Duplicate: Error {}
    struct Missing: Error {}
    struct Offline: Error {}

    var rows: [String: SyncRecordRow] { records[currentUser] ?? [:] }
    var vault: SyncKeyVaultRow? { vaults[currentUser] }

    func rows(of userId: String) -> [String: SyncRecordRow] { records[userId] ?? [:] }

    func fetchKeyVault(userId: String) async throws -> SyncKeyVaultRow? {
        if isUnreachable { throw Offline() }
        return vaults[userId]
    }

    func createKeyVault(_ row: SyncKeyVaultRow, userId: String) async throws {
        guard vaults[userId] == nil else { throw Duplicate() }
        try writeVault(row, userId: userId)
    }

    func replaceKeyVault(_ row: SyncKeyVaultRow, userId: String) async throws {
        guard vaults[userId] != nil else { throw Missing() }
        try writeVault(row, userId: userId)
    }

    private func writeVault(_ row: SyncKeyVaultRow, userId: String) throws {
        if isUnreachable { throw Offline() }
        if dropsNextVaultWrite {
            dropsNextVaultWrite = false
            throw Offline()
        }
        vaults[userId] = row.addressed(to: userId)
        if losesNextVaultReply {
            losesNextVaultReply = false
            throw Offline()
        }
    }

    func push(_ items: [SyncPushItem]) async throws -> [SyncRecordRow] {
        precondition(items.count <= 500, "push_records accepts at most 500 items")
        pushCalls.append(items)
        if items.count > maxPushItems { throw SyncRemoteError.tooLarge }
        var written: [SyncRecordRow] = []
        for item in items {
            let existing = rows[item.id].map { (version: $0.version, collection: $0.collection) }
            guard SyncMerge.serverAccepts(incoming: item.version, incomingCollection: item.collection, existing: existing) else {
                continue
            }
            let row = SyncRecordRow(item: item, seq: nextSeq())
            records[currentUser, default: [:]][item.id] = row
            written.append(row)
        }
        return written
    }

    func pull(userId: String, after cursor: Int64, limit: Int) async throws -> [SyncRecordRow] {
        pullCursors.append(cursor)
        pullLimits.append(limit)
        if isUnreachable { throw Offline() }
        await onPull?()
        let page = Array(rows(of: userId).values.filter { $0.seq > cursor }.sorted { $0.seq < $1.seq }.prefix(limit))
        if page.reduce(0, { $0 + $1.ct.count }) > maxPageCharacters { throw SyncRemoteError.tooLarge }
        return page
    }

    func startCountingPulls(maxPageCharacters: Int = .max) {
        self.maxPageCharacters = maxPageCharacters
        pullCursors = []
        pullLimits = []
    }

    func deleteAccount() async throws {
        try onDeleteAccount?()
        records[currentUser] = nil
        vaults[currentUser] = nil
    }

    /// Writes a row as-is (corrupt, foreign or future rows).
    func insertRaw(id: String, collection: String, nonce: String, ct: String, modifiedAt: Int64 = 1_800_000_000_000) {
        records[currentUser, default: [:]][id] = SyncRecordRow(id: id, collection: collection, nonce: nonce, ct: ct,
                                                               modifiedAt: modifiedAt, deviceId: "other",
                                                               deleted: false, seq: nextSeq())
    }

    private func nextSeq() -> Int64 {
        seq += 1
        return seq
    }
}

final class SyncMemoryKeyStore: SyncDataKeyStore {
    var data: Data?
    var owner: String?
    var pending: [String: SyncPendingKey] = [:]
    func loadDataKey() -> (data: Data, owner: String)? {
        guard let data, let owner else { return nil }
        return (data, owner)
    }
    func saveDataKey(_ data: Data, owner: String) throws {
        self.data = data
        self.owner = owner
    }
    func removeDataKey() {
        data = nil
        owner = nil
    }
    func pendingKey(for userId: String) -> SyncPendingKey? { pending[userId] }
    func savePendingKey(_ pending: SyncPendingKey, for userId: String) throws { self.pending[userId] = pending }
    func clearPendingKey(for userId: String) { pending[userId] = nil }
}

final class SyncMemorySecretVault: SyncSecretVault {
    var values: [String: String] = [:]
    func secret(for providerId: String) -> String? { values[providerId] }
    func setSecret(_ value: String, for providerId: String) throws { values[providerId] = value }
    func removeSecret(for providerId: String) { values[providerId] = nil }
}

final class SyncTestFlag {
    var isOn: Bool
    init(_ isOn: Bool) { self.isOn = isOn }
}

/// One simulated install: its own store, defaults, Keychain stand-ins and engine.
@MainActor
struct SyncTestDevice {
    static let userId = "7f2c1e9a-3b4d-4e5f-8a9b-0c1d2e3f4a5b"
    static let dataKey = try! SyncDataKey(rawBytes: Data(repeating: 0x42, count: 32))

    let store: LeafyStore
    let defaults: SyncDefaults
    let secretVault = SyncMemorySecretVault()
    let sharesAIKeys: SyncTestFlag
    let secrets: SyncSecretsBridge
    let engine: SyncEngine
    let session: SyncEngine.Session

    init(server: SyncFakeServer, sharesAIKeys: Bool = false, appVersion: String = "1") {
        store = LeafyStore(inMemory: true)
        let suite = "SyncEngineTests.\(UUID().uuidString)"
        let userDefaults = UserDefaults(suiteName: suite)!
        userDefaults.removePersistentDomain(forName: suite)
        defaults = SyncDefaults(defaults: userDefaults)
        let flag = SyncTestFlag(sharesAIKeys)
        self.sharesAIKeys = flag
        let secrets = SyncSecretsBridge(vault: secretVault, defaults: defaults, isEnabled: { flag.isOn })
        self.secrets = secrets
        engine = SyncEngine(store: store, remote: server, defaults: defaults, secrets: secrets, appVersion: appVersion)
        session = SyncEngine.Session(userId: Self.userId, dataKey: Self.dataKey, deviceId: store.deviceId)
    }

    @discardableResult
    func sync() async throws -> SyncEngine.Report {
        try await engine.run(session)
    }
}

// MARK: - Engine

@Suite("Sync engine — two devices and a fake server")
@MainActor
struct SyncEngineTests {
    private let cipher = SyncRecordCipher(userId: SyncTestDevice.userId, dataKey: SyncTestDevice.dataKey)

    @Test func syncTwoDevicesConverge() async throws {
        let server = SyncFakeServer()
        let phone = SyncTestDevice(server: server)
        let mac = SyncTestDevice(server: server)
        phone.store.save(Note(id: "n1", title: "Ask about cycle 3", body: "Tingling"))
        mac.store.save(Fact(id: "f1", category: .goal, label: "Walk", value: "Every morning"))

        try await phone.sync()
        try await mac.sync()
        try await phone.sync()

        #expect(phone.store.notes.map(\.title) == ["Ask about cycle 3"])
        #expect(mac.store.notes.map(\.title) == ["Ask about cycle 3"])
        #expect(phone.store.facts.map(\.label) == ["Walk"])
        #expect(mac.store.facts.map(\.label) == ["Walk"])
        #expect(phone.store.pendingCount == 0)
        #expect(mac.store.pendingCount == 0)
        #expect(server.rows.count == 2)
    }

    @Test func syncServerOnlySeesCiphertext() async throws {
        let server = SyncFakeServer()
        let phone = SyncTestDevice(server: server)
        phone.store.save(Note(id: "n-secret", title: "Private words", body: "Nobody else should read this"))
        try await phone.sync()
        let row = try #require(server.rows["n-secret"])
        #expect(!row.ct.contains("Private"))
        let decoded = try SyncCrypto.decodeBase64(row.ct, field: "ct")
        #expect(String(decoding: decoded, as: UTF8.self).contains("Private") == false)
        let opened = try cipher.open(row)
        #expect(String(decoding: opened.json, as: UTF8.self).contains("Private words"))
    }

    @Test func syncTombstonesPropagate() async throws {
        let server = SyncFakeServer()
        let phone = SyncTestDevice(server: server)
        let mac = SyncTestDevice(server: server)
        let note = Note(id: "n-gone", title: "Delete me", body: "")
        phone.store.save(note)
        try await phone.sync()
        try await mac.sync()
        #expect(mac.store.notes.count == 1)

        phone.store.delete(note)
        try await phone.sync()
        try await mac.sync()

        #expect(mac.store.notes.isEmpty)
        let row = try #require(server.rows["n-gone"])
        #expect(row.deleted)
        #expect(try cipher.open(row).json == RecordCodec.emptyObject)
    }

    @Test func syncStalePushLosesAndPullBringsTheWinner() async throws {
        let server = SyncFakeServer()
        let phone = SyncTestDevice(server: server)
        let mac = SyncTestDevice(server: server)
        phone.store.save(Note(id: "n-race", title: "Original", body: ""))
        try await phone.sync()
        try await mac.sync()

        var older = try #require(phone.store.item(Note.self, id: "n-race"))
        older.title = "Edited on the phone first"
        phone.store.save(older)
        try await Task.sleep(for: .milliseconds(5))
        var newer = try #require(mac.store.item(Note.self, id: "n-race"))
        newer.title = "Edited on the Mac later"
        mac.store.save(newer)

        try await mac.sync()
        let report = try await phone.sync()

        #expect(report.superseded == 1)
        #expect(phone.store.notes.first?.title == "Edited on the Mac later")
        #expect(phone.store.pendingCount == 0)
        let row = try #require(server.rows["n-race"])
        #expect(String(decoding: try cipher.open(row).json, as: UTF8.self).contains("Edited on the Mac later"))
    }

    @Test func syncUndecryptableAndUnknownRowsAreSkippedAndCursorAdvances() async throws {
        let server = SyncFakeServer()
        let phone = SyncTestDevice(server: server)
        let mac = SyncTestDevice(server: server)
        server.insertRaw(id: "n-bad", collection: "notes", nonce: SyncCrypto.base64(Data(repeating: 1, count: 12)),
                         ct: SyncCrypto.base64(Data(repeating: 7, count: 40)))
        phone.store.save(Note(id: "n-good", title: "Readable", body: ""))
        try await phone.sync()
        let futureItem = try SyncRecordCipher(userId: SyncTestDevice.userId, dataKey: SyncTestDevice.dataKey)
            .seal(SyncPlainRecord(id: "g1", collection: .notes, json: Data("{}".utf8), modifiedAt: 5, deviceId: "x", deleted: false))
        server.insertRaw(id: "g1", collection: "garden_beds", nonce: futureItem.nonce, ct: futureItem.ct)

        let report = try await mac.sync()

        #expect(mac.store.notes.map(\.id) == ["n-good"])
        #expect(report.skipped == 1)
        #expect(report.ignored == 1)
        let maxSeq = server.rows.values.map(\.seq).max() ?? 0
        #expect(mac.defaults.cursor(for: SyncTestDevice.userId) == maxSeq)

        try await mac.sync()
        #expect(server.pullCursors.last == maxSeq)
    }

    @Test func syncPushesInBatchesOf200() async throws {
        let server = SyncFakeServer()
        let phone = SyncTestDevice(server: server)
        phone.store.saveAll((0..<450).map { Note(id: "bulk-\($0)", title: "Note \($0)", body: "") })

        let report = try await phone.sync()

        #expect(server.pushCalls.map(\.count) == [200, 200, 50])
        #expect(report.pushed == 450)
        #expect(server.rows.count == 450)
        #expect(phone.store.pendingCount == 0)
    }

    @Test func syncPullsInPagesOf500() async throws {
        let server = SyncFakeServer()
        let phone = SyncTestDevice(server: server)
        let mac = SyncTestDevice(server: server)
        phone.store.saveAll((0..<1001).map { Note(id: "page-\($0)", title: "Note \($0)", body: "") })
        try await phone.sync()
        let phonePulls = server.pullCursors.count

        try await mac.sync()

        let macCursors = Array(server.pullCursors.dropFirst(phonePulls))
        #expect(macCursors.count == 3)
        #expect(macCursors.first == 0)
        #expect(mac.store.notes.count == 1001)
        #expect(mac.defaults.cursor(for: SyncTestDevice.userId) == server.rows.values.map(\.seq).max())
    }

    @Test func syncLocalOnlyOversizedDocumentsStayHome() async throws {
        let server = SyncFakeServer()
        let phone = SyncTestDevice(server: server)
        phone.store.save(Note(id: "n-small", title: "Small", body: ""))
        let huge = String(repeating: "a", count: RecordCodec.maxSyncedBytes + 10)
        phone.store.save(Note(id: "n-huge", title: "Huge", body: huge))

        try await phone.sync()

        #expect(server.rows["n-small"] != nil)
        #expect(server.rows["n-huge"] == nil)
    }

    @Test func syncLaterEditsArePushedAgain() async throws {
        let server = SyncFakeServer()
        let phone = SyncTestDevice(server: server)
        phone.store.save(Note(id: "n1", title: "One", body: ""))
        try await phone.sync()
        var note = try #require(phone.store.item(Note.self, id: "n1"))
        note.title = "Two"
        phone.store.save(note)
        #expect(phone.store.pendingCount == 1)
        try await phone.sync()
        #expect(phone.store.pendingCount == 0)
        #expect(String(decoding: try cipher.open(#require(server.rows["n1"])).json, as: UTF8.self).contains("Two"))
    }

    // MARK: Secrets

    @Test func syncAIKeysTravelOnlyWhileSharingIsOn() async throws {
        let server = SyncFakeServer()
        let phone = SyncTestDevice(server: server, sharesAIKeys: true)
        let ipad = SyncTestDevice(server: server, sharesAIKeys: true)
        let watcher = SyncTestDevice(server: server, sharesAIKeys: false)
        phone.secretVault.values["anthropic"] = "test-anthropic-key"

        try await phone.sync()
        let row = try #require(server.rows["secret:anthropic"])
        #expect(row.collection == "secrets")
        #expect(!row.ct.contains("test-anthropic-key"))

        try await ipad.sync()
        try await watcher.sync()
        #expect(ipad.secretVault.values["anthropic"] == "test-anthropic-key")
        #expect(watcher.secretVault.values["anthropic"] == nil)
        // Secrets never enter the record store.
        #expect(ipad.store.pendingCount == 0)

        // Unchanged keys aren't pushed again.
        let pushesBefore = server.pushCalls.count
        try await phone.sync()
        #expect(server.pushCalls.count == pushesBefore)

        // Turning sharing off sends nothing, so no other device loses its copy.
        phone.sharesAIKeys.isOn = false
        try await phone.sync()
        #expect(server.pushCalls.count == pushesBefore)
        #expect(server.rows["secret:anthropic"]?.deleted == false)

        // Only removing the key, while sharing, tells the others.
        phone.sharesAIKeys.isOn = true
        phone.secretVault.values["anthropic"] = nil
        try await phone.sync()
        #expect(server.rows["secret:anthropic"]?.deleted == false)
        phone.secrets.noteEdit(providerId: "anthropic", removed: true)
        try await phone.sync()
        #expect(server.rows["secret:anthropic"]?.deleted == true)
        try await ipad.sync()
        #expect(ipad.secretVault.values["anthropic"] == "test-anthropic-key")
    }

    @Test func syncSecretWithUnknownProviderIsIgnored() async throws {
        let server = SyncFakeServer()
        let ipad = SyncTestDevice(server: server, sharesAIKeys: true)
        let json = try RecordCodec.encode(SecretRecord(providerId: "mystery", value: "x"), preserving: nil)
        let item = try cipher.seal(SyncPlainRecord(id: "secret:mystery", collection: .secrets, json: json,
                                                   modifiedAt: 10, deviceId: "d", deleted: false))
        _ = try await server.push([item])
        let report = try await ipad.sync()
        #expect(ipad.secretVault.values.isEmpty)
        #expect(report.applied == 0)
    }
}

// MARK: - Keys

@Suite("Sync keys — key vault flows")
@MainActor
struct SyncKeyManagerTests {
    private let userId = SyncTestDevice.userId

    private func makeManager(_ server: SyncFakeServer, store: SyncMemoryKeyStore = SyncMemoryKeyStore()) -> (SyncKeyManager, SyncMemoryKeyStore) {
        (SyncKeyManager(remote: server, keyStore: store), store)
    }

    @Test func syncFirstDeviceCreatesTheVaultAndASecondDeviceUnlocksWithTheRecoveryKey() async throws {
        let server = SyncFakeServer()
        let (first, firstStore) = makeManager(server)
        guard case .ready(let dataKey, let recoveryKey?) = try await first.prepare(userId: userId) else {
            Issue.record("First device should create a key and a recovery key")
            return
        }
        #expect(server.vault != nil)
        #expect(firstStore.data == dataKey.rawBytes)

        let (second, secondStore) = makeManager(server)
        #expect(try await second.prepare(userId: userId) == .needsRecoveryKey)

        let wrong = try RecoveryKey.generate().text
        await #expect(throws: SyncKeyError.recoveryKeyMismatch) {
            _ = try await second.unlock(userId: userId, recoveryKeyText: wrong)
        }
        #expect(secondStore.data == nil)

        let typed = recoveryKey.text.lowercased().replacingOccurrences(of: "-", with: " ")
        let unlocked = try await second.unlock(userId: userId, recoveryKeyText: typed)
        #expect(unlocked == dataKey)
        #expect(secondStore.data == dataKey.rawBytes)
        #expect(try await second.prepare(userId: userId) == .ready(dataKey, newRecoveryKey: nil))
    }

    @Test func syncNewRecoveryKeyReplacesTheOldOne() async throws {
        let server = SyncFakeServer()
        let (first, _) = makeManager(server)
        guard case .ready(let dataKey, let oldKey?) = try await first.prepare(userId: userId) else {
            Issue.record("Expected a new key")
            return
        }
        let newKey = try await first.rotateRecoveryKey(userId: userId)
        #expect(newKey != oldKey)

        let (third, _) = makeManager(server)
        _ = try await third.prepare(userId: userId)
        await #expect(throws: SyncKeyError.recoveryKeyMismatch) {
            _ = try await third.unlock(userId: userId, recoveryKeyText: oldKey.text)
        }
        let (fourth, _) = makeManager(server)
        _ = try await fourth.prepare(userId: userId)
        #expect(try await fourth.unlock(userId: userId, recoveryKeyText: newKey.text) == dataKey)
    }

    @Test func syncKeyFromAnotherAccountIsNotReused() async throws {
        let server = SyncFakeServer()
        let keyStore = SyncMemoryKeyStore()
        let (manager, _) = makeManager(server, store: keyStore)
        try keyStore.saveDataKey(Data(repeating: 9, count: 32), owner: "someone-else")
        #expect(manager.localKey(for: userId) == nil)
        #expect(keyStore.data == nil)
    }

    @Test func syncForgetRemovesTheKey() async throws {
        let server = SyncFakeServer()
        let (manager, keyStore) = makeManager(server)
        _ = try await manager.prepare(userId: userId)
        #expect(keyStore.data != nil)
        manager.forget(userId: userId)
        #expect(keyStore.data == nil)
        #expect(keyStore.pending.isEmpty)
    }

    @Test func syncBadlyTypedKeysExplainThemselves() async throws {
        let server = SyncFakeServer()
        let (first, _) = makeManager(server)
        _ = try await first.prepare(userId: userId)
        let (second, _) = makeManager(server)
        _ = try await second.prepare(userId: userId)
        do {
            _ = try await second.unlock(userId: userId, recoveryKeyText: "ABCD-EFGH")
            Issue.record("Expected a length error")
        } catch {
            #expect(SyncErrorText.message(for: error) == "A recovery key has 52 letters and numbers. This one has 8.")
        }
    }
}

// MARK: - Service, config and wording

@Suite("Sync service without Supabase keys")
@MainActor
struct SyncServiceOfflineTests {
    @Test func syncConfigRejectsMissingAndPlaceholderValues() {
        #expect(SyncConfig.parse(url: nil, anonKey: "key") == nil)
        #expect(SyncConfig.parse(url: "", anonKey: "key") == nil)
        #expect(SyncConfig.parse(url: "$(SUPABASE_URL)", anonKey: "key") == nil)
        #expect(SyncConfig.parse(url: "https://abc.supabase.co", anonKey: "$(SUPABASE_ANON_KEY)") == nil)
        #expect(SyncConfig.parse(url: "https://your-project-ref.supabase.co", anonKey: "your-anon-public-key") == nil)
        #expect(SyncConfig.parse(url: "http://abc.supabase.co", anonKey: "key") == nil)
        #expect(SyncConfig.parse(url: "http://localhost:54321", anonKey: "key") != nil)
        let config = SyncConfig.parse(url: " https://abc.supabase.co ", anonKey: "public-anon")
        #expect(config?.url.host == "abc.supabase.co")
        #expect(config?.anonKey == "public-anon")
    }

    @Test func syncServiceIsANoOpWhenNotConfigured() async {
        let service = SyncService(config: nil, defaults: SyncDefaults(defaults: UserDefaults(suiteName: "SyncServiceOfflineTests")!))
        let store = LeafyStore(inMemory: true)
        service.start(store: store)
        #expect(service.status == .notConfigured)
        #expect(!service.isConfigured)
        service.scheduleSync(reason: "local change")
        await service.syncNow()
        service.handle(url: URL(string: "leafy://auth-callback?code=abc")!)
        #expect(service.status == .notConfigured)
        #expect(!service.isSignedIn)
        #expect(await service.sendEmailCode(to: "a@example.com") == false)
    }

    @Test func syncErrorWordsArePlain() {
        #expect(SyncErrorText.message(for: URLError(.notConnectedToInternet)) == SyncErrorText.offline)
        #expect(SyncErrorText.message(for: SyncKeyError.recoveryKeyMismatch) == "That recovery key doesn't match.")
        #expect(SyncErrorText.isCancellation(CancellationError()))
        #expect(SyncErrorText.signInMessage(for: URLError(.cancelled)) == nil)
        struct Wrapper: Error { let underlying: Error }
        #expect(SyncErrorText.urlError(in: Wrapper(underlying: URLError(.timedOut)))?.code == .timedOut)
    }

    @Test func syncEmailHelpers() {
        #expect(SyncEmailCode.sanitize("12 34-56 78") == "123456")
        #expect(SyncEmailCode.isComplete("123456"))
        #expect(!SyncEmailCode.isComplete("12345"))
        #expect(SyncEmailCode.isPlausibleEmail("sam@example.com"))
        #expect(!SyncEmailCode.isPlausibleEmail("sam@example"))
        #expect(!SyncEmailCode.isPlausibleEmail("sam example.com"))
        let nonce = SyncAppleNonce.make()
        #expect(nonce.raw.count == 32)
        #expect(nonce.hashed.count == 64)
    }
}
