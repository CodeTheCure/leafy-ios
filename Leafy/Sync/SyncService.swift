import Foundation
import LeafySync
import Network
import Observation
import OSLog
import Supabase

// CONTRACT (owned by the Sync work). AppModel and Settings call this API. Supabase auth + the
// end-to-end encrypted engine (docs/SYNC.md). Fully functional as a no-op when the Supabase keys are
// absent: no client is created and nothing touches the network.
//
// Files: SyncService (state, start, sync), +Account (sign-in, recovery key), +Scheduling (timers,
// lifecycle, background refresh, connectivity), SyncEngine, SyncKeyManager, SyncRemote, SyncRealtime,
// SyncSecretsBridge, SyncConfig, SyncLocalState, SyncAuth, SyncErrorText.

@MainActor
@Observable
final class SyncService {
    static let shared = SyncService()

    enum Status: Equatable {
        /// No Supabase URL/key in this build — sync is off, everything works locally.
        case notConfigured
        case signedOut
        /// Signed in but this device doesn't have the data key yet.
        case needsRecoveryKey
        /// The data on this iPhone came from another account: the person decides before anything syncs.
        case needsAccountChoice
        /// A first recovery key is waiting to be saved; nothing is uploaded until it is.
        case needsKeyConfirmation
        case idle(lastSync: Date?)
        case syncing
        case error(String)
    }

    var status: Status = .notConfigured

    var isConfigured: Bool { config != nil }

    // MARK: - What Settings shows

    /// The signed-in account (nil when signed out).
    var account: SyncAccount?
    var lastSyncDate: Date?
    /// Local changes waiting to upload.
    var pendingCount = 0
    /// The last sync problem in plain words (nil when the last sync worked).
    var lastError: String?
    /// The last sign-in problem in plain words, shown next to the sign-in buttons.
    var signInError: String?
    /// A recovery key that was just created and must be saved. Shown once; cleared by "I've saved it".
    var recoveryKeyToSave: RecoveryKey?
    /// A sign-in or key step is in progress.
    var isBusy = false
    var isOnline = true
    var localOnlyCount: Int { store?.localOnlyCount ?? 0 }
    /// The data key is on this device and sync can run.
    var isReady: Bool { activeSession != nil }
    var isSignedIn: Bool { account != nil }
    /// Sign-in methods this build offers.
    let signInMethods = SyncSignInMethod.allCases

    // MARK: - Internals (shared with the extensions)

    @ObservationIgnored let config: SyncConfig?
    @ObservationIgnored var client: SupabaseClient?
    @ObservationIgnored weak var store: LeafyStore?
    @ObservationIgnored let defaults: SyncDefaults
    @ObservationIgnored var keyManager: SyncKeyManager?
    @ObservationIgnored var engine: SyncEngine?
    @ObservationIgnored var remote: SyncRemote?
    @ObservationIgnored var secrets: SyncSecretsBridge?
    /// The data key while its first recovery key is still unsaved.
    @ObservationIgnored var unconfirmedKey: SyncDataKey?
    @ObservationIgnored var isDeletingAccount = false
    @ObservationIgnored var turnOffKeySharing: () -> Void = { AppSettings.shared.syncAIKeys = false }
    @ObservationIgnored var activeSession: SyncEngine.Session?
    @ObservationIgnored let realtime = SyncRealtime()
    @ObservationIgnored var authTask: Task<Void, Never>?
    @ObservationIgnored var debounceTask: Task<Void, Never>?
    @ObservationIgnored var periodicTask: Task<Void, Never>?
    @ObservationIgnored var lifecycleTasks: [Task<Void, Never>] = []
    @ObservationIgnored var isRunning = false
    @ObservationIgnored var rerunRequested = false
    @ObservationIgnored var isPreparingKeys = false
    @ObservationIgnored var isAppActive = false
    @ObservationIgnored var appleNonce: SyncAppleNonce?
    @ObservationIgnored var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var started = false
    @ObservationIgnored let log = Logger(subsystem: "org.codethecure.leafy", category: "sync")

    init(config: SyncConfig? = SyncConfig.load(), defaults: SyncDefaults = SyncDefaults()) {
        self.config = config
        self.defaults = defaults
        lastSyncDate = defaults.lastSyncDate
        status = config == nil ? .notConfigured : .signedOut
    }

    // MARK: - Contract API

    /// Called once at launch with the store (from `App.init`).
    func start(store: LeafyStore) {
        guard !started else { return }
        started = true
        self.store = store
        pendingCount = store.pendingCount
        guard let config else {
            status = .notConfigured
            return
        }
        let client = SupabaseClient(
            supabaseURL: config.url,
            supabaseKey: config.anonKey,
            options: SupabaseClientOptions(auth: .init(storage: SyncKeychainAuthStorage(),
                                                       redirectToURL: SyncConfig.redirectURL, flowType: .pkce,
                                                       emitLocalSessionAsInitialSession: true)))
        self.client = client
        attach(store: store, remote: SyncSupabaseRemote(client: client, config: config), keyStore: SyncKeychainDataKeyStore(),
               secretVault: SyncKeychainSecretVault(), sharesKeys: { AppSettings.shared.syncAIKeys })
        status = .signedOut
        registerBackgroundRefresh()
        observeLifecycle()
        observeConnectivity()
        listenForAuthChanges(client)
    }

    /// Connects the parts that talk to the server and the Keychain (tests pass fakes).
    func attach(store: LeafyStore, remote: SyncRemote, keyStore: SyncDataKeyStore, secretVault: SyncSecretVault,
                sharesKeys: @escaping @MainActor () -> Bool) {
        self.store = store
        self.remote = remote
        keyManager = SyncKeyManager(remote: remote, keyStore: keyStore)
        let bridge = SyncSecretsBridge(vault: secretVault, defaults: defaults, isEnabled: sharesKeys)
        secrets = bridge
        engine = SyncEngine(store: store, remote: remote, defaults: defaults, secrets: bridge)
    }

    /// Debounced sync: 2 s after a local change, sooner for foreground/Realtime.
    func scheduleSync(reason: String) {
        if let store { pendingCount = store.pendingCount }
        guard config != nil, account != nil else { return }
        guard activeSession != nil else {
            // Keys aren't ready (for example the first attempt was offline): try again on foreground,
            // reconnect or Realtime — not on every keystroke-sized local edit.
            if !isWaitingForPerson, reason != "local change" { Task { await prepareKeys() } }
            return
        }
        debounceTask?.cancel()
        let delay = Self.debounce(for: reason)
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    /// Push then pull now.
    func syncNow() async {
        guard let engine, let session = activeSession else { return }
        if isRunning {
            rerunRequested = true
            return
        }
        guard isOnline else {
            lastError = SyncErrorText.offline
            status = .error(SyncErrorText.offline)
            return
        }
        isRunning = true
        repeat {
            rerunRequested = false
            status = .syncing
            do {
                let report = try await engine.run(session) { [weak self] in self?.isCurrent(session) ?? false }
                guard activeSession == session else { break }
                log.info("Sync done: pushed \(report.pushed), pulled \(report.pulled), applied \(report.applied), skipped \(report.skipped)")
                let now = Date()
                lastSyncDate = now
                defaults.lastSyncDate = now
                lastError = nil
                status = .idle(lastSync: now)
            } catch {
                guard activeSession == session else { break }
                if SyncErrorText.isCancellation(error) {
                    status = .idle(lastSync: lastSyncDate)
                } else {
                    log.error("Sync failed: \(error.localizedDescription, privacy: .public)")
                    let message = SyncErrorText.message(for: error)
                    lastError = message
                    status = .error(message)
                }
                break
            }
        } while rerunRequested
        isRunning = false
        pendingCount = store?.pendingCount ?? 0
        // A new account asked for a sync while the old one's run was still ending.
        if activeSession != session, rerunRequested {
            rerunRequested = false
            await syncNow()
        }
    }

    /// Whether a run started for `session` may still read and write for it.
    private func isCurrent(_ session: SyncEngine.Session) -> Bool {
        guard activeSession == session else { return false }
        guard let client else { return true }
        return client.auth.currentSession?.user.id.uuidString.lowercased() == session.userId
    }

    /// "Sync now" / "Try again": finishes key setup if an earlier attempt failed, otherwise syncs.
    func retry() async {
        if activeSession == nil {
            if account != nil, !isWaitingForPerson { await prepareKeys() }
        } else {
            await syncNow()
        }
    }

    var isWaitingForPerson: Bool {
        status == .needsRecoveryKey || status == .needsAccountChoice || status == .needsKeyConfirmation
    }

    /// Auth callback deep links (`leafy://auth-callback…`): OAuth / magic-link PKCE code exchange.
    func handle(url: URL) {
        guard let client else { return }
        Task {
            do {
                try await client.auth.session(from: url)
                signInError = nil
            } catch {
                log.error("Auth callback failed: \(error.localizedDescription, privacy: .public)")
                if SyncErrorText.signInMessage(for: error) != nil {
                    signInError = "That sign-in link didn't work. Try signing in again."
                }
            }
        }
    }

    // MARK: - Auth state

    private func listenForAuthChanges(_ client: SupabaseClient) {
        authTask = Task { [weak self] in
            for await change in client.auth.authStateChanges {
                guard let self else { return }
                await self.handleAuthChange(change.event, user: change.session?.user)
            }
        }
    }

    private func handleAuthChange(_ event: AuthChangeEvent, user: User?) async {
        if event == .signedOut {
            await resetAfterSignOut(forgetDevice: false, userId: account?.userId)
            return
        }
        guard let user else {
            if event == .initialSession { status = .signedOut }
            return
        }
        await signIn(SyncAccount(user: user))
    }

    private static func debounce(for reason: String) -> Double {
        switch reason {
        case "local change": return 2
        case "realtime": return 1
        default: return 0.5
        }
    }
}
