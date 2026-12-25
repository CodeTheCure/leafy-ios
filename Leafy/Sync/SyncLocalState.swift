import Foundation
import LeafySync

/// Non-secret sync bookkeeping in UserDefaults: pull cursors per account, which account this
/// device last merged with, who owns the local data key, and the AI-key sync state. Secrets
/// themselves never live here.
final class SyncDefaults {
    private let defaults: UserDefaults

    private enum Keys {
        static let cursorPrefix = "sync.cursor."
        static let secretsPrefix = "sync.secrets."
        static let dataOwner = "sync.lastAccount"
        static let needsFullUpload = "sync.needsFullUpload"
        static let skippedPrefix = "sync.skipped."
        static let secretsSkippedPrefix = "sync.secretsSkipped."
        static let secretEdits = "sync.secretEdits"
        static let lastSyncDate = "sync.lastSyncDate"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: Cursor (docs/SYNC.md §4: persist `cursor = max(seq)`)

    func cursor(for userId: String) -> Int64 {
        (defaults.object(forKey: Keys.cursorPrefix + userId) as? NSNumber)?.int64Value ?? 0
    }

    func setCursor(_ cursor: Int64, for userId: String) {
        defaults.set(NSNumber(value: cursor), forKey: Keys.cursorPrefix + userId)
    }

    // MARK: Accounts

    /// The account the data on this iPhone belongs to. It outlives sign-out and "Forget this device"
    /// and deleting the account; only deleting the data clears it.
    var dataOwner: String? {
        get { defaults.string(forKey: Keys.dataOwner) }
        set { defaults.set(newValue, forKey: Keys.dataOwner) }
    }

    /// Set until everything on this iPhone has been queued for the owner's account.
    var needsFullUpload: Bool {
        get { defaults.bool(forKey: Keys.needsFullUpload) }
        set { defaults.set(newValue, forKey: Keys.needsFullUpload) }
    }

    var lastSyncDate: Date? {
        get { defaults.object(forKey: Keys.lastSyncDate) as? Date }
        set { defaults.set(newValue, forKey: Keys.lastSyncDate) }
    }

    // MARK: Rows this build couldn't read

    func skippedRows(for userId: String) -> SyncSkippedRows? {
        decoded(SyncSkippedRows.self, Keys.skippedPrefix + userId)
    }

    func setSkippedRows(_ rows: SyncSkippedRows?, for userId: String) {
        store(rows, Keys.skippedPrefix + userId)
    }

    /// The first key row passed over while sharing was off.
    func skippedSecretsSeq(for userId: String) -> Int64? {
        (defaults.object(forKey: Keys.secretsSkippedPrefix + userId) as? NSNumber)?.int64Value
    }

    func setSkippedSecretsSeq(_ seq: Int64?, for userId: String) {
        defaults.set(seq.map(NSNumber.init(value:)), forKey: Keys.secretsSkippedPrefix + userId)
    }

    // MARK: AI keys (`secrets` collection)

    func secretStates(for userId: String) -> [String: SyncSecretState] {
        decoded([String: SyncSecretState].self, Keys.secretsPrefix + userId) ?? [:]
    }

    func setSecretStates(_ states: [String: SyncSecretState], for userId: String) {
        store(states, Keys.secretsPrefix + userId)
    }

    /// Keys the person saved or removed here and that haven't been sent yet.
    var secretEdits: [String: SyncSecretEdit] {
        get { decoded([String: SyncSecretEdit].self, Keys.secretEdits) ?? [:] }
        set { store(newValue, Keys.secretEdits) }
    }

    // MARK: Resetting

    /// Start this account from the beginning: everything is pulled again.
    func resetSyncState(for userId: String) {
        [Keys.cursorPrefix, Keys.secretsPrefix, Keys.skippedPrefix, Keys.secretsSkippedPrefix]
            .forEach { defaults.removeObject(forKey: $0 + userId) }
    }

    /// "Forget this device": sync starts over next time. Who owns the data is remembered.
    func forget(userId: String?) {
        if let userId { resetSyncState(for: userId) }
        defaults.removeObject(forKey: Keys.lastSyncDate)
        defaults.removeObject(forKey: Keys.secretEdits)
    }

    /// The data is gone: nobody owns what is left.
    func clearOwner() {
        dataOwner = nil
        needsFullUpload = false
    }

    private func decoded<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private func store<T: Encodable>(_ value: T?, _ key: String) {
        guard let value else { return defaults.removeObject(forKey: key) }
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}

struct SyncSkippedRows: Codable, Equatable {
    var lowestSeq: Int64
    var appVersion: String
}

struct SyncSecretEdit: Codable, Equatable {
    var at: Int64
    var removed: Bool
}

/// What this device last knew about one synced AI key: its version and a fingerprint of the value
/// (SHA-256, never the value itself), so unchanged keys aren't re-sent.
struct SyncSecretState: Codable, Equatable {
    var modifiedAt: Int64
    var deviceId: String
    /// Fingerprint of the last value pushed or pulled; nil after this device stopped sharing.
    var fingerprint: String?
    var deleted: Bool
}

/// A recovery key waiting for "I've saved it".
struct SyncPendingKey: Codable, Equatable {
    var text: String
    /// True for an account's first key: nothing is uploaded until the person has saved it.
    var isFirstSetup: Bool

    var recoveryKey: RecoveryKey? { try? RecoveryKey(text: text) }
}

/// The data key with the account it belongs to, and recovery keys not yet confirmed. All of it is in
/// the Keychain, so a reinstall (which clears UserDefaults) can't separate a key from its owner.
protocol SyncDataKeyStore: AnyObject {
    func loadDataKey() -> (data: Data, owner: String)?
    func saveDataKey(_ data: Data, owner: String) throws
    func removeDataKey()
    func pendingKey(for userId: String) -> SyncPendingKey?
    func savePendingKey(_ pending: SyncPendingKey, for userId: String) throws
    func clearPendingKey(for userId: String)
}

/// The Keychain, `AfterFirstUnlockThisDeviceOnly` (docs/SYNC.md §2).
final class SyncKeychainDataKeyStore: SyncDataKeyStore {
    private struct Stored: Codable {
        var owner: String
        var key: Data
    }

    private static func pendingAccount(_ userId: String) -> String { "sync.recoveryKeyToSave.\(userId)" }

    func loadDataKey() -> (data: Data, owner: String)? {
        guard let raw = KeychainStore.data(KeychainStore.Key.dataKey),
              let stored = try? JSONDecoder().decode(Stored.self, from: raw) else { return nil }
        return (stored.key, stored.owner)
    }

    func saveDataKey(_ data: Data, owner: String) throws {
        try KeychainStore.set(JSONEncoder().encode(Stored(owner: owner, key: data)), for: KeychainStore.Key.dataKey)
    }

    func removeDataKey() { KeychainStore.remove(KeychainStore.Key.dataKey) }

    func pendingKey(for userId: String) -> SyncPendingKey? {
        KeychainStore.data(Self.pendingAccount(userId)).flatMap { try? JSONDecoder().decode(SyncPendingKey.self, from: $0) }
    }

    func savePendingKey(_ pending: SyncPendingKey, for userId: String) throws {
        try KeychainStore.set(JSONEncoder().encode(pending), for: Self.pendingAccount(userId))
    }

    func clearPendingKey(for userId: String) { KeychainStore.remove(Self.pendingAccount(userId)) }
}

/// AI provider keys for the `secrets` collection. Keychain in the app, memory in tests.
protocol SyncSecretVault: AnyObject {
    func secret(for providerId: String) -> String?
    func setSecret(_ value: String, for providerId: String) throws
    func removeSecret(for providerId: String)
}

final class SyncKeychainSecretVault: SyncSecretVault {
    func secret(for providerId: String) -> String? {
        KeychainStore.string(KeychainStore.Key.provider(providerId))
    }

    func setSecret(_ value: String, for providerId: String) throws {
        try KeychainStore.set(value, for: KeychainStore.Key.provider(providerId))
    }

    func removeSecret(for providerId: String) { KeychainStore.remove(KeychainStore.Key.provider(providerId)) }
}
