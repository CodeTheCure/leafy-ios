import LeafyCore
import SwiftUI

@main
struct LeafyApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = LeafyStore.shared
    @State private var model = AppModel.shared
    @State private var settings = AppSettings.shared

    init() {
        // Order matters: notification actions can launch the app in the background.
        NotificationScheduler.shared.configure()
        AppModel.shared.wire(store: LeafyStore.shared)
        // Background tasks can only be registered during launch, even when sync starts later.
        SyncService.shared.registerBackgroundRefresh()
        SettingsExport.removeOldExports()
        VisitSummaryPDF.removeOldSummaries()
        if LeafyStore.shared.isAvailable { SyncService.shared.start(store: LeafyStore.shared) }
        LeafyLaunch.applyUITestingArguments()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if store.isAvailable { RootView() } else { StorageProblemView() }
            }
                .environment(store)
                .environment(model)
                .environment(settings)
                .onOpenURL { model.handle(url: $0) }
                .onContinueUserActivity("org.codethecure.leafy.talk") { _ in model.presentAssistant(listen: true) }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            if store.reopenIfNeeded() { SyncService.shared.start(store: store) }
            guard store.isAvailable else { return }
            WidgetBridge.shared.ingestInbox(into: store)
            if settings.historyRetentionDays > 0 { store.pruneHistory(olderThanDays: settings.historyRetentionDays) }
            NotificationScheduler.shared.reschedule(store: store)
            WidgetBridge.shared.refresh(from: store)
            SyncService.shared.scheduleSync(reason: "foreground")
        }
    }
}

/// Launch arguments used by UI tests and screenshot runs (never set in normal use).
enum LeafyLaunch {
    @MainActor
    static func applyUITestingArguments() {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-leafySkipOnboarding") { AppSettings.shared.onboardingDone = true }
        if arguments.contains("-leafyResetOnboarding") { AppSettings.shared.onboardingDone = false }
        if arguments.contains("-leafySampleData") { SampleData.seedIfEmpty(LeafyStore.shared) }
        if let index = arguments.firstIndex(of: "-leafyTab"), index + 1 < arguments.count,
           let tab = AppTab(rawValue: arguments[index + 1]) {
            AppModel.shared.selectedTab = tab
        }
        if let index = arguments.firstIndex(of: "-leafyJournalSection"), index + 1 < arguments.count,
           let section = JournalSection(rawValue: arguments[index + 1]) {
            AppModel.shared.journalSection = section
        }
        if arguments.contains("-leafyOpenSampleChat") {
            AppModel.shared.selectedTab = .chat
            AppModel.shared.openChatId = SampleData.sampleChatId
        }
        if arguments.contains("-leafyOpenAssistant") {
            AppModel.shared.presentAssistant(listen: !arguments.contains("-leafyTyped"))
        }
    }
}
