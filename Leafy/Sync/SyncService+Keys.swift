import Foundation
import LeafySync

/// Whose data this is, getting the data key ready, and leaving an account.
extension SyncService {
    /// A sign-in (or the stored session at launch).
    func signIn(_ next: SyncAccount) async {
        let isNewUser = account?.userId != next.userId
        account = next
        guard isNewUser else { return }
        signInError = nil
        // Cleared before the first wait, so a run for the previous account stops at its next step.
        activeSession = nil
        unconfirmedKey = nil
        recoveryKeyToSave = nil
        await stopActivity()
        await prepareKeys()
    }

    /// Reads the key vault and gets the data key ready (or asks for what's needed).
    func prepareKeys() async {
        guard let account, let keyManager, !isPreparingKeys, !isDeletingAccount else { return }
        if needsAccountChoice(for: account.userId) {
            status = .needsAccountChoice
            return
        }
        isPreparingKeys = true
        status = .syncing
        let result: Result<SyncKeyState, Error>
        do {
            result = .success(try await keyManager.prepare(userId: account.userId))
        } catch {
            result = .failure(error)
        }
        isPreparingKeys = false
        // The account changed while we waited: that answer was for someone else.
        guard self.account?.userId == account.userId else { return await prepareKeys() }
        switch result {
        case .success(.ready(let key, let unsaved?)):
            unconfirmedKey = key
            recoveryKeyToSave = unsaved
            lastError = nil
            status = .needsKeyConfirmation
        case .success(.ready(let key, nil)):
            recoveryKeyToSave = keyManager.pendingKey(for: account.userId)?.recoveryKey
            activate(key)
        case .success(.needsRecoveryKey):
            activeSession = nil
            status = .needsRecoveryKey
        case .failure(let error):
            log.error("Key setup failed: \(error.localizedDescription, privacy: .public)")
            let message = SyncErrorText.message(for: error)
            lastError = message
            status = .error(message)
        }
    }

    /// The data key is on this device: start syncing.
    func activate(_ key: SyncDataKey) {
        guard let account, let store else { return }
        if defaults.dataOwner != account.userId {
            // First account on this iPhone, or nothing of the last one's is left here.
            if defaults.dataOwner != nil {
                store.discardTombstones()
                forgetLastPersonsChoices()
            }
            adopt(account.userId)
            defaults.needsFullUpload = true
        }
        if defaults.needsFullUpload, store.markAllPending() { defaults.needsFullUpload = false }
        activeSession = SyncEngine.Session(userId: account.userId, dataKey: key, deviceId: store.deviceId)
        pendingCount = store.pendingCount
        status = .idle(lastSync: lastSyncDate)
        startRealtime()
        startPeriodicSync()
        Task { await syncNow() }
    }

    // MARK: - Which account the data belongs to

    private func needsAccountChoice(for userId: String) -> Bool {
        guard let owner = defaults.dataOwner, owner != userId else { return false }
        return store?.hasRecords ?? false
    }

    /// Makes `userId` the owner. Coming from another account, nothing carries over by itself.
    private func adopt(_ userId: String) {
        // Any position left from an earlier visit would skip data this iPhone no longer has.
        defaults.resetSyncState(for: userId)
        if defaults.dataOwner != nil {
            defaults.secretEdits = [:]
            defaults.lastSyncDate = nil
            lastSyncDate = nil
            turnOffKeySharing()
        }
        defaults.dataOwner = userId
    }

    /// "Add what's on this iPhone to this account".
    func addLocalDataToAccount() async {
        guard status == .needsAccountChoice, let account, let store, store.discardTombstones() else { return }
        adopt(account.userId)
        defaults.needsFullUpload = true
        await prepareKeys()
    }

    /// "Start fresh with this account's data": removes the local copy, and the last person's AI keys and choices.
    func startFreshWithAccount() async {
        guard status == .needsAccountChoice, let account, let store, store.wipeLocal() else { return }
        LeafySurfaces.clear()
        forgetLastPersonsChoices()
        adopt(account.userId)
        defaults.needsFullUpload = false
        await prepareKeys()
    }

    /// AI keys and privacy choices belong to a person, not to the iPhone. A recovery key they haven't
    /// confirmed saving stays: it may be their only way back into their own account.
    private func forgetLastPersonsChoices() {
        secrets?.removeFromThisDevice()
        CloudConsent.set(nil)
        AppSettings.shared.forgetPersonalChoices()
    }

    // MARK: - Recovery key

    /// "I've saved it": the key leaves this device, and a waiting first sync starts.
    func confirmRecoveryKeySaved() {
        if let account { keyManager?.confirmSaved(userId: account.userId) }
        recoveryKeyToSave = nil
        guard let key = unconfirmedKey else { return }
        unconfirmedKey = nil
        activate(key)
    }

    // MARK: - Leaving

    /// Stops timers and Realtime (sign-out, account switch).
    func stopActivity() async {
        debounceTask?.cancel()
        debounceTask = nil
        stopPeriodicSync()
        await realtime.stop()
    }

    func resetAfterSignOut(forgetDevice: Bool, userId: String?) async {
        activeSession = nil
        unconfirmedKey = nil
        recoveryKeyToSave = nil
        account = nil
        lastError = nil
        status = config == nil ? .notConfigured : .signedOut
        await stopActivity()
        guard forgetDevice else { return }
        keyManager?.forget(userId: userId)
        defaults.forget(userId: userId)
        lastSyncDate = nil
    }

    /// After "Delete everything" has wiped the data: nobody owns this iPhone's data any more.
    func forgetDataOwner() {
        defaults.clearOwner()
    }

    /// Deletes the account and everything synced to it. What's on this iPhone stays.
    func deleteAccount() async throws {
        guard account != nil, let remote else { return }
        isBusy = true
        isDeletingAccount = true
        defer {
            isBusy = false
            isDeletingAccount = false
        }
        // Nothing may sync while the account is going away.
        let session = activeSession
        activeSession = nil
        await stopActivity()
        do {
            try await remote.deleteAccount()
        } catch {
            activeSession = session
            if session != nil {
                startRealtime()
                startPeriodicSync()
            }
            throw error
        }
        // The data here still belongs to this person: the next account to sign in is asked, not given it.
        turnOffKeySharing()
        await signOut(forgetDevice: true)
    }
}
