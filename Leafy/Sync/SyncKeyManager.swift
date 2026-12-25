import Foundation
import LeafySync
import OSLog

/// Where this device stands with the account's data key after sign-in (docs/SYNC.md §2).
enum SyncKeyState: Equatable {
    /// The DEK is on this device. `newRecoveryKey` is set when one was just created and must be saved.
    case ready(SyncDataKey, newRecoveryKey: RecoveryKey?)
    /// The account has a key vault but this device has no DEK: ask for the recovery key.
    case needsRecoveryKey
}

/// Creates, unwraps and re-wraps the data key. The DEK lives only in the Keychain; the server only
/// sees the wrap. A new key and its recovery key are saved here before the wrap is uploaded, so a
/// lost reply or a force-quit can't leave the account locked with a key nobody has seen.
@MainActor
final class SyncKeyManager {
    private let remote: SyncRemote
    private let keyStore: SyncDataKeyStore
    private let random: SyncRandom
    private let log = Logger(subsystem: "org.codethecure.leafy", category: "sync")

    init(remote: SyncRemote, keyStore: SyncDataKeyStore, random: SyncRandom = .system) {
        self.remote = remote
        self.keyStore = keyStore
        self.random = random
    }

    /// The DEK on this device for `userId`, if any. A key that belongs to another account is removed.
    func localKey(for userId: String) -> SyncDataKey? {
        guard let stored = keyStore.loadDataKey() else { return nil }
        guard stored.owner == userId else {
            log.info("Removing a data key that belongs to another account")
            keyStore.removeDataKey()
            return nil
        }
        return try? SyncDataKey(rawBytes: stored.data)
    }

    func pendingKey(for userId: String) -> SyncPendingKey? {
        keyStore.pendingKey(for: userId)
    }

    func confirmSaved(userId: String) {
        keyStore.clearPendingKey(for: userId)
    }

    /// After sign-in: use the local key, create the first one, or ask for the recovery key.
    /// `newRecoveryKey` is set while the account's first key still has to be saved.
    func prepare(userId: String) async throws -> SyncKeyState {
        if let key = localKey(for: userId) {
            return try await prepareWithLocalKey(key, userId: userId)
        }
        guard let vault = try await remote.fetchKeyVault(userId: userId) else {
            return try await createFirstKey(userId: userId)
        }
        // A recovery key saved here before the data key was lost opens the vault again.
        if let pending = keyStore.pendingKey(for: userId), let recoveryKey = pending.recoveryKey,
           let key = try? SyncKeyVault.unwrap(vault, recoveryKey: recoveryKey, userId: userId) {
            try keyStore.saveDataKey(key.rawBytes, owner: userId)
            return .ready(key, newRecoveryKey: pending.isFirstSetup ? recoveryKey : nil)
        }
        keyStore.clearPendingKey(for: userId)
        return .needsRecoveryKey
    }

    /// This device already has the key: carry on (even offline). A vault made by another device with
    /// a different key wins; a missing vault is uploaded again.
    private func prepareWithLocalKey(_ key: SyncDataKey, userId: String) async throws -> SyncKeyState {
        let pending = keyStore.pendingKey(for: userId)
        let unsaved = pending?.isFirstSetup == true ? pending?.recoveryKey : nil
        let vault: SyncKeyVaultRow?
        do {
            vault = try await remote.fetchKeyVault(userId: userId)
        } catch {
            // Never show a first recovery key without knowing that the server holds its wrap.
            if unsaved != nil { throw error }
            log.info("Key vault check skipped: \(error.localizedDescription, privacy: .public)")
            return .ready(key, newRecoveryKey: unsaved)
        }
        guard let vault else { return try await upload(key, userId: userId, reusing: pending?.recoveryKey) }
        guard let pending, let recoveryKey = pending.recoveryKey,
              (try? SyncKeyVault.unwrap(vault, recoveryKey: recoveryKey, userId: userId)) != key else {
            return .ready(key, newRecoveryKey: unsaved)
        }
        keyStore.clearPendingKey(for: userId)
        // A first setup whose wrap isn't there lost to another device. A changed key that never
        // arrived leaves the old one working.
        guard pending.isFirstSetup else { return .ready(key, newRecoveryKey: nil) }
        keyStore.removeDataKey()
        return .needsRecoveryKey
    }

    private func createFirstKey(userId: String) async throws -> SyncKeyState {
        let dataKey = try SyncDataKey.generate(random: random)
        try keyStore.saveDataKey(dataKey.rawBytes, owner: userId)
        return try await upload(dataKey, userId: userId, reusing: nil)
    }

    /// Saves the recovery key, then uploads the wrap. On an error the server's vault is compared with
    /// ours before anything is thrown away.
    private func upload(_ key: SyncDataKey, userId: String, reusing: RecoveryKey?) async throws -> SyncKeyState {
        let recoveryKey = try reusing ?? RecoveryKey.generate(random: random)
        try keyStore.savePendingKey(SyncPendingKey(text: recoveryKey.compactText, isFirstSetup: true), for: userId)
        let row = try SyncKeyVault.wrap(key, recoveryKey: recoveryKey, userId: userId, random: random)
        do {
            try await remote.createKeyVault(row, userId: userId)
        } catch {
            guard let server = try? await remote.fetchKeyVault(userId: userId) else { throw error }
            guard server.wrappedDek == row.wrappedDek else {
                keyStore.removeDataKey()
                keyStore.clearPendingKey(for: userId)
                return .needsRecoveryKey
            }
        }
        return .ready(key, newRecoveryKey: recoveryKey)
    }

    /// New device: unwrap with the typed or scanned recovery key. Throws `RecoveryKeyError` for text
    /// that isn't a key and `SyncKeyError.recoveryKeyMismatch` ("That recovery key doesn't match.").
    /// The vault is always fetched: another device may have changed the recovery key.
    func unlock(userId: String, recoveryKeyText: String) async throws -> SyncDataKey {
        let recoveryKey = try RecoveryKey(text: recoveryKeyText)
        guard let vault = try await remote.fetchKeyVault(userId: userId) else {
            throw SyncKeyError.malformedVault("no saved key")
        }
        let dataKey = try SyncKeyVault.unwrap(vault, recoveryKey: recoveryKey, userId: userId)
        try keyStore.saveDataKey(dataKey.rawBytes, owner: userId)
        keyStore.clearPendingKey(for: userId)
        return dataKey
    }

    /// "Create a new recovery key": re-wraps the same DEK; the old recovery key stops working.
    func rotateRecoveryKey(userId: String) async throws -> RecoveryKey {
        guard let dataKey = localKey(for: userId) else { throw SyncKeyError.malformedVault("no key on this device") }
        let recoveryKey = try RecoveryKey.generate(random: random)
        let row = try SyncKeyVault.wrap(dataKey, recoveryKey: recoveryKey, userId: userId, random: random)
        let previous = keyStore.pendingKey(for: userId)
        try keyStore.savePendingKey(SyncPendingKey(text: recoveryKey.compactText, isFirstSetup: false), for: userId)
        do {
            if try await remote.fetchKeyVault(userId: userId) == nil {
                try await remote.createKeyVault(row, userId: userId)
            } else {
                try await remote.replaceKeyVault(row, userId: userId)
            }
        } catch {
            // Unreachable: keep the new key, the next check finds out which one the server holds.
            guard let server = try? await remote.fetchKeyVault(userId: userId) else { throw error }
            if server.wrappedDek == row.wrappedDek { return recoveryKey }
            if let previous {
                try keyStore.savePendingKey(previous, for: userId)
            } else {
                keyStore.clearPendingKey(for: userId)
            }
            throw error
        }
        return recoveryKey
    }

    /// "Forget this device": this account's keys leave the Keychain.
    func forget(userId: String? = nil) {
        if let userId { keyStore.clearPendingKey(for: userId) }
        if userId == nil || keyStore.loadDataKey()?.owner == userId { keyStore.removeDataKey() }
    }
}
