import BackgroundTasks
import Foundation
import Network
import UIKit

/// When sync runs (docs/SYNC.md §4): sign-in/unlock, app foreground, every 60 s while active,
/// 2 s after local changes, on Realtime changes, and opportunistically in the background.
extension SyncService {
    static let backgroundTaskId = "org.codethecure.leafy.sync"
    static let periodicInterval: Double = 60
    private static let backgroundInterval: TimeInterval = 15 * 60
    private static let backgroundReadyWait = 10

    // MARK: - Every 60 s while active

    func startPeriodicSync() {
        // Activation happens after launch, so the app state is safe to read here.
        if !isAppActive, UIApplication.shared.applicationState == .active { isAppActive = true }
        guard periodicTask == nil, isAppActive, activeSession != nil else { return }
        periodicTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.periodicInterval))
                guard !Task.isCancelled, let self else { return }
                // Tries again if Realtime never connected.
                self.startRealtime()
                await self.syncNow()
            }
        }
    }

    func stopPeriodicSync() {
        periodicTask?.cancel()
        periodicTask = nil
    }

    // MARK: - Realtime

    func startRealtime() {
        guard let client, let account else { return }
        realtime.start(client: client, userId: account.userId) { [weak self] in
            self?.scheduleSync(reason: "realtime")
        }
    }

    // MARK: - App lifecycle

    func observeLifecycle() {
        let center = NotificationCenter.default
        let active = Task { [weak self] in
            for await _ in center.notifications(named: UIApplication.didBecomeActiveNotification) {
                guard let self else { return }
                self.isAppActive = true
                self.startPeriodicSync()
            }
        }
        let background = Task { [weak self] in
            for await _ in center.notifications(named: UIApplication.didEnterBackgroundNotification) {
                guard let self else { return }
                self.isAppActive = false
                self.stopPeriodicSync()
                self.scheduleBackgroundRefresh()
            }
        }
        lifecycleTasks = [active, background]
    }

    // MARK: - Connectivity

    func observeConnectivity() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                guard let self, self.isOnline != online else { return }
                self.isOnline = online
                if online {
                    if case .error(SyncErrorText.offline) = self.status { self.status = .idle(lastSync: self.lastSyncDate) }
                    self.scheduleSync(reason: "online")
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "org.codethecure.leafy.sync.path"))
        pathMonitor = monitor
    }

    // MARK: - Background refresh (BGAppRefreshTask)

    /// Must run before launch finishes — `start(store:)` is called from `App.init`.
    func registerBackgroundRefresh() {
        guard !SyncBackgroundRegistration.isRegistered else { return }
        SyncBackgroundRegistration.isRegistered = true
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.backgroundTaskId, using: nil) { task in
            Task { @MainActor in
                SyncService.shared.handleBackgroundRefresh(task)
            }
        }
        if !registered { log.error("Background sync couldn't be registered") }
    }

    func scheduleBackgroundRefresh() {
        guard activeSession != nil else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.backgroundTaskId)
        request.earliestBeginDate = Date().addingTimeInterval(Self.backgroundInterval)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            log.info("Background sync not scheduled: \(error.localizedDescription, privacy: .public)")
        }
    }

    func handleBackgroundRefresh(_ task: BGTask) {
        scheduleBackgroundRefresh()
        let work = Task { @MainActor [weak self] in
            guard let self else { return false }
            // A background launch signs in from the stored session first; give it a moment.
            for _ in 0..<Self.backgroundReadyWait where self.activeSession == nil {
                try? await Task.sleep(for: .seconds(1))
            }
            await self.syncNow()
            return self.lastError == nil
        }
        task.expirationHandler = { work.cancel() }
        Task {
            let success = await work.value
            task.setTaskCompleted(success: success)
        }
    }
}

/// `BGTaskScheduler.register` may only be called once per launch.
private enum SyncBackgroundRegistration {
    nonisolated(unsafe) static var isRegistered = false
}
