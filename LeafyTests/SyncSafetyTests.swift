import Foundation
@testable import Leafy
import LeafyCore
import LeafySync
import Testing

private let ada = SyncTestDevice.userId
private let ben = "0b9d2f4c-1a2b-4c3d-9e8f-7a6b5c4d3e2f"

/// The whole sync service against the in-memory server and Keychain.
@MainActor
private final class Phone {
    let server = SyncFakeServer()
    let keys = SyncMemoryKeyStore()
    let vault = SyncMemorySecretVault()
    let sharing = SyncTestFlag(false)
    let store = LeafyStore(inMemory: true)
    let defaults: SyncDefaults
    let service: SyncService

    init() {
        let suite = "SyncSafetyTests.\(UUID().uuidString)"
        defaults = SyncDefaults(defaults: UserDefaults(suiteName: suite)!)
        service = SyncService(config: nil, defaults: defaults)
        let flag = sharing
        service.turnOffKeySharing = { flag.isOn = false }
        service.attach(store: store, remote: server, keyStore: keys, secretVault: vault, sharesKeys: { flag.isOn })
    }

    func signIn(_ userId: String) async {
        server.currentUser = userId
        await service.signIn(SyncAccount(userId: userId, email: nil, method: .email))
        await settle()
    }

    /// Signs in and saves the first recovery key, so sync is running.
    func setUp(_ userId: String) async {
        await signIn(userId)
        service.confirmRecoveryKeySaved()
        await settle()
    }

    func signOut(forget: Bool = false) async {
        await service.signOut(forgetDevice: forget)
    }

    func settle() async {
        for _ in 0..<3 {
            await service.syncNow()
            while service.isRunning { await Task.yield() }
        }
    }
}

@Suite("Sync safety: accounts, keys and leaving")
@MainActor
struct SyncAccountSafetyTests {
    @Test func nothingIsUploadedUntilTheRecoveryKeyIsSaved() async {
        let phone = Phone()
        phone.store.save(Note(id: "n1", title: "Mine", body: ""))

        await phone.signIn(ada)
        #expect(phone.service.status == .needsKeyConfirmation)
        #expect(phone.service.recoveryKeyToSave != nil)
        #expect(phone.server.pushCalls.isEmpty)

        phone.service.confirmRecoveryKeySaved()
        await phone.settle()
        #expect(phone.server.rows["n1"] != nil)
        #expect(phone.keys.pending.isEmpty)
    }

    @Test func anotherAccountGetsNothingUntilThePersonChooses() async {
        let phone = Phone()
        phone.store.save(Note(id: "n1", title: "Ada's", body: ""))
        await phone.setUp(ada)
        await phone.signOut(forget: true)

        await phone.signIn(ben)

        #expect(phone.service.status == .needsAccountChoice)
        #expect(phone.server.rows(of: ben).isEmpty)
        #expect(phone.server.vault == nil)
        #expect(phone.store.notes.count == 1)
    }

    @Test func cancellingTheChoiceSignsOutAndKeepsEverything() async {
        let phone = Phone()
        phone.store.save(Note(id: "n1", title: "Ada's", body: ""))
        await phone.setUp(ada)
        await phone.signOut()
        await phone.signIn(ben)

        await phone.signOut()

        #expect(phone.service.account == nil)
        #expect(phone.defaults.dataOwner == ada)
        #expect(phone.keys.owner == ada)
        #expect(phone.store.notes.count == 1)
    }

    @Test func addingSendsWhatIsOnThePhoneToTheNewAccountWithoutOldDeletions() async {
        let phone = Phone()
        let gone = Note(id: "gone", title: "Deleted", body: "")
        phone.store.saveAll([Note(id: "n1", title: "Keep", body: ""), gone])
        await phone.setUp(ada)
        phone.store.delete(gone)
        phone.sharing.isOn = true
        await phone.signOut()
        await phone.signIn(ben)

        await phone.service.addLocalDataToAccount()
        phone.service.confirmRecoveryKeySaved()
        await phone.settle()

        #expect(Set(phone.server.rows(of: ben).keys) == ["n1"])
        #expect(phone.defaults.dataOwner == ben)
        #expect(!phone.sharing.isOn)
    }

    @Test func startingFreshRemovesTheLocalCopyAndSendsNoneOfIt() async {
        let phone = Phone()
        phone.store.save(Note(id: "n1", title: "Ada's", body: ""))
        phone.vault.values["anthropic"] = "key-of-ada"
        await phone.setUp(ada)
        await phone.signOut()
        await phone.signIn(ben)

        await phone.service.startFreshWithAccount()
        phone.service.confirmRecoveryKeySaved()
        await phone.settle()

        #expect(phone.store.notes.isEmpty)
        #expect(phone.server.rows(of: ben).isEmpty)
        #expect(phone.server.rows(of: ada).count == 1)
        #expect(phone.vault.values.isEmpty)
    }

    /// With nothing saved here there is nothing to ask about, but the last person's AI key still goes.
    @Test func theNextAccountNeverGetsTheLastOnesKeys() async {
        let phone = Phone()
        await phone.setUp(ada)
        phone.vault.values["anthropic"] = "key-of-ada"
        await phone.signOut()
        await phone.setUp(ben)

        #expect(phone.defaults.dataOwner == ben)
        #expect(phone.vault.values.isEmpty)
    }

    @Test func aRunForTheOldAccountStopsWhenTheAccountChanges() async throws {
        let server = SyncFakeServer()
        let sender = SyncTestDevice(server: server)
        sender.store.save(Note(id: "n3", title: "Waiting", body: ""))
        try await sender.sync()
        let receiver = SyncTestDevice(server: server)
        let isCurrent = SyncTestFlag(true)
        server.onPull = { isCurrent.isOn = false }

        await #expect(throws: CancellationError.self) {
            _ = try await receiver.engine.run(receiver.session) { isCurrent.isOn }
        }

        #expect(receiver.store.notes.isEmpty)
        #expect(receiver.defaults.cursor(for: ada) == 0)
    }

    @Test func deleteEverythingSignsOutAndSendsNothingAfterwards() async {
        let phone = Phone()
        phone.sharing.isOn = true
        phone.vault.values["anthropic"] = "test-key"
        phone.store.save(Note(id: "n1", title: "Mine", body: ""))
        await phone.setUp(ada)
        let sent = phone.server.pushCalls.count

        await phone.service.signOut(forgetDevice: true)
        phone.store.wipeLocal()
        phone.service.forgetDataOwner()
        await phone.service.syncNow()

        #expect(phone.service.account == nil)
        #expect(!phone.service.isReady)
        #expect(phone.keys.data == nil)
        #expect(phone.defaults.dataOwner == nil)
        #expect(phone.defaults.cursor(for: ada) == 0)
        #expect(phone.server.pushCalls.count == sent)
        #expect(phone.server.rows(of: ada).values.allSatisfy { !$0.deleted })
    }

    @Test func deletingTheAccountRemovesTheServerCopyAndKeepsThePhone() async throws {
        let phone = Phone()
        phone.store.save(Note(id: "n1", title: "Mine", body: ""))
        await phone.setUp(ada)

        try await phone.service.deleteAccount()

        #expect(phone.server.rows(of: ada).isEmpty)
        #expect(phone.service.account == nil)
        #expect(phone.keys.data == nil)
        #expect(phone.store.notes.count == 1)

        // Someone else signs in next: they are asked, and get nothing by themselves.
        await phone.signIn(ben)
        #expect(phone.service.status == .needsAccountChoice)
        #expect(phone.server.rows(of: ben).isEmpty)
    }

    @Test func deletingTheOtherAccountKeepsWhoseDataThisIs() async throws {
        let phone = Phone()
        phone.store.save(Note(id: "n1", title: "Ada's", body: ""))
        await phone.setUp(ada)
        await phone.signOut()
        await phone.signIn(ben)

        try await phone.service.deleteAccount()

        #expect(phone.defaults.dataOwner == ada)
    }

    @Test func aWipeThatFailsKeepsWhoseDataThisIs() async {
        let phone = Phone()
        phone.store.save(Note(id: "n1", title: "Ada's", body: ""))
        await phone.setUp(ada)
        phone.store.willSave = { throw CocoaError(.fileWriteOutOfSpace) }
        phone.store.onFailure = { _ in }

        await SettingsErase.everything(store: phone.store, sync: phone.service)

        #expect(phone.defaults.dataOwner == ada)
        #expect(phone.store.notes.count == 1)
    }

    @Test func anAccountThatComesBackAfterAWipeGetsItsDataAgain() async {
        let phone = Phone()
        phone.store.save(Note(id: "n1", title: "Ada's", body: ""))
        await phone.setUp(ada)
        let recovery = phone.server.vault
        #expect(recovery != nil)
        // Data gone and nobody owns the phone, but an old position in Ada's records is left over.
        phone.store.wipeLocal()
        phone.defaults.clearOwner()
        phone.service.activeSession = nil

        await phone.service.prepareKeys()
        await phone.settle()

        #expect(phone.store.notes.map(\.title) == ["Ada's"])
    }

    @Test func aFailedAccountDeletionLeavesSyncRunning() async {
        let phone = Phone()
        await phone.setUp(ada)
        phone.server.onDeleteAccount = { throw SyncFakeServer.Offline() }

        await #expect(throws: SyncFakeServer.Offline.self) { try await phone.service.deleteAccount() }

        #expect(phone.service.isReady)
        #expect(phone.keys.data != nil)
        #expect(phone.defaults.dataOwner == ada)
    }
}

@Suite("Sync safety: lost replies and lost keys")
@MainActor
struct SyncKeySafetyTests {
    private func manager(_ server: SyncFakeServer, _ keys: SyncMemoryKeyStore) -> SyncKeyManager {
        SyncKeyManager(remote: server, keyStore: keys)
    }

    private func setupKey(_ state: SyncKeyState) throws -> (SyncDataKey, RecoveryKey) {
        guard case .ready(let key, let recovery?) = state else {
            Issue.record("Expected a key waiting to be saved, got \(state)")
            throw CancellationError()
        }
        return (key, recovery)
    }

    @Test func aLostReplyStillShowsTheRightRecoveryKey() async throws {
        let server = SyncFakeServer()
        let keys = SyncMemoryKeyStore()
        server.losesNextVaultReply = true

        let (key, recovery) = try setupKey(try await manager(server, keys).prepare(userId: ada))

        let vault = try #require(server.vault)
        #expect(try SyncKeyVault.unwrap(vault, recoveryKey: recovery, userId: ada) == key)
    }

    @Test func anUploadThatNeverArrivedIsRetriedWithTheSameKeys() async throws {
        let server = SyncFakeServer()
        let keys = SyncMemoryKeyStore()
        server.dropsNextVaultWrite = true
        await #expect(throws: SyncFakeServer.Offline.self) { _ = try await manager(server, keys).prepare(userId: ada) }
        let saved = try #require(keys.pending[ada]?.recoveryKey)
        let data = try #require(keys.data)

        let (key, recovery) = try setupKey(try await manager(server, keys).prepare(userId: ada))

        #expect(recovery == saved)
        #expect(key.rawBytes == data)
        #expect(server.vault != nil)
    }

    @Test func offlineNeverShowsARecoveryKeyThatMayNotBeOnTheServer() async throws {
        let server = SyncFakeServer()
        let keys = SyncMemoryKeyStore()
        server.dropsNextVaultWrite = true
        await #expect(throws: SyncFakeServer.Offline.self) { _ = try await manager(server, keys).prepare(userId: ada) }
        server.isUnreachable = true

        await #expect(throws: SyncFakeServer.Offline.self) { _ = try await manager(server, keys).prepare(userId: ada) }
    }

    @Test func aSavedRecoveryKeyBringsBackALostDataKey() async throws {
        let server = SyncFakeServer()
        let keys = SyncMemoryKeyStore()
        let (key, recovery) = try setupKey(try await manager(server, keys).prepare(userId: ada))
        keys.removeDataKey()

        let (again, shown) = try setupKey(try await manager(server, keys).prepare(userId: ada))

        #expect(again == key)
        #expect(shown == recovery)
    }

    @Test func aLostReplyWhileChangingTheKeyReturnsTheNewOne() async throws {
        let server = SyncFakeServer()
        let keys = SyncMemoryKeyStore()
        let manager = manager(server, keys)
        let (key, _) = try setupKey(try await manager.prepare(userId: ada))
        manager.confirmSaved(userId: ada)
        server.losesNextVaultReply = true

        let next = try await manager.rotateRecoveryKey(userId: ada)

        #expect(try SyncKeyVault.unwrap(try #require(server.vault), recoveryKey: next, userId: ada) == key)
    }

    @Test func aChangeThatNeverArrivedKeepsTheOldKeyWorking() async throws {
        let server = SyncFakeServer()
        let keys = SyncMemoryKeyStore()
        let manager = manager(server, keys)
        let (key, old) = try setupKey(try await manager.prepare(userId: ada))
        manager.confirmSaved(userId: ada)
        server.dropsNextVaultWrite = true

        await #expect(throws: SyncFakeServer.Offline.self) { _ = try await manager.rotateRecoveryKey(userId: ada) }

        #expect(keys.pending.isEmpty)
        #expect(try SyncKeyVault.unwrap(try #require(server.vault), recoveryKey: old, userId: ada) == key)
    }

    @Test func aKeyChangedOnAnotherDeviceWorksAtOnce() async throws {
        let server = SyncFakeServer()
        let first = manager(server, SyncMemoryKeyStore())
        let (key, _) = try setupKey(try await first.prepare(userId: ada))
        let second = manager(server, SyncMemoryKeyStore())
        #expect(try await second.prepare(userId: ada) == .needsRecoveryKey)

        let next = try await first.rotateRecoveryKey(userId: ada)

        #expect(try await second.unlock(userId: ada, recoveryKeyText: next.text) == key)
    }
}

@Suite("Sync safety: nothing is skipped for good")
@MainActor
struct SyncEngineSafetyTests {
    @Test func aPageThatCannotBeSavedIsAskedForAgain() async throws {
        let server = SyncFakeServer()
        let phone = SyncTestDevice(server: server)
        phone.store.saveAll((0..<700).map { Note(id: "p-\($0)", title: "Note", body: "") })
        try await phone.sync()
        let mac = SyncTestDevice(server: server)
        var saves = 0
        mac.store.willSave = {
            saves += 1
            if saves == 2 { throw CocoaError(.fileWriteOutOfSpace) }
        }

        await #expect(throws: CocoaError.self) { _ = try await mac.sync() }
        #expect(mac.store.notes.count == 500)
        let firstPage = mac.defaults.cursor(for: ada)

        mac.store.willSave = {}
        try await mac.sync()

        #expect(server.pullCursors.contains(firstPage))
        #expect(mac.store.notes.count == 700)
    }

    @Test func anUnreadableRowIsFetchedAgainAfterAnUpdateAndOnlyOnce() async throws {
        let server = SyncFakeServer()
        let future = try SyncRecordCipher(userId: ada, dataKey: SyncTestDevice.dataKey)
            .seal(SyncPlainRecord(id: "g1", collection: .notes, json: Data("{}".utf8), modifiedAt: 5, deviceId: "x", deleted: false))
        server.insertRaw(id: "g1", collection: "garden_beds", nonce: future.nonce, ct: future.ct)
        let skippedSeq = try #require(server.rows["g1"]?.seq)
        let old = SyncTestDevice(server: server, appVersion: "1")
        try await old.sync()
        try await old.sync()
        #expect(server.pullCursors.last == skippedSeq)

        let updated = SyncEngine(store: old.store, remote: server, defaults: old.defaults, secrets: old.secrets, appVersion: "2")
        let report = try await updated.run(old.session)
        #expect(report.pulled == 1)
        #expect(try await updated.run(old.session).pulled == 0)
    }

    @Test func turningSharingOnFetchesKeysPassedOverEarlier() async throws {
        let server = SyncFakeServer()
        let mac = SyncTestDevice(server: server, sharesAIKeys: true)
        mac.secretVault.values["anthropic"] = "mac-key"
        try await mac.sync()
        let phone = SyncTestDevice(server: server)
        try await phone.sync()
        #expect(phone.secretVault.values["anthropic"] == nil)

        phone.sharesAIKeys.isOn = true
        try await phone.sync()

        #expect(phone.secretVault.values["anthropic"] == "mac-key")
    }

    @Test func anOlderPhoneKeyDoesNotReplaceTheSharedOne() async throws {
        let server = SyncFakeServer()
        let mac = SyncTestDevice(server: server, sharesAIKeys: true)
        mac.secretVault.values["anthropic"] = "mac-key"
        try await mac.sync()
        let phone = SyncTestDevice(server: server, sharesAIKeys: true)
        phone.secretVault.values["anthropic"] = "stale-phone-key"

        try await phone.sync()
        try await mac.sync()

        #expect(phone.secretVault.values["anthropic"] == "mac-key")
        #expect(mac.secretVault.values["anthropic"] == "mac-key")
    }

    @Test func aKeyJustTypedOnThePhoneIsShared() async throws {
        let server = SyncFakeServer()
        let mac = SyncTestDevice(server: server, sharesAIKeys: true)
        mac.secretVault.values["anthropic"] = "mac-key"
        try await mac.sync()
        let phone = SyncTestDevice(server: server, sharesAIKeys: true)
        try await Task.sleep(for: .milliseconds(5))
        phone.secretVault.values["anthropic"] = "new-phone-key"
        phone.secrets.noteEdit(providerId: "anthropic", removed: false)

        try await phone.sync()
        try await mac.sync()

        #expect(mac.secretVault.values["anthropic"] == "new-phone-key")
    }

    @Test func anOverLongItemStaysOnThePhoneUncut() async throws {
        let server = SyncFakeServer()
        let phone = SyncTestDevice(server: server)
        let title = String(repeating: "a", count: 201)
        phone.store.save(Note(id: "long", title: title, body: ""))

        try await phone.sync()

        #expect(server.rows["long"] == nil)
        #expect(phone.store.localOnlyCount == 1)
        #expect(phone.store.notes.first?.title == title)
    }
}
