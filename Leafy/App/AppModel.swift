import Foundation
import LeafyCore
import Observation
import SwiftUI

enum AppTab: String, CaseIterable, Identifiable, Hashable {
    case today, journal, chat, notes, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Today"
        case .journal: return "Journal"
        case .chat: return "Chat"
        case .notes: return "Notes"
        case .settings: return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .today: return "sun.max"
        case .journal: return "heart.text.square"
        case .chat: return "bubble.left.and.text.bubble.right"
        case .notes: return "note.text"
        case .settings: return "gearshape"
        }
    }
}

/// Journal sections, for deep links ("leafy://journal/medications").
enum JournalSection: String, CaseIterable, Identifiable, Hashable {
    case symptoms, medications, appointments

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// App-wide navigation and presentation state, plus the wiring between the store and the
/// services that react to changes (sync, notifications, widgets).
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    var selectedTab: AppTab = .today
    var journalSection: JournalSection = .symptoms
    /// The Leafy assistant sheet.
    var isAssistantPresented = false
    /// Start listening as soon as the assistant sheet opens.
    var assistantStartsListening = true
    /// Goes up with every request to listen, so an already open sheet can start too.
    private(set) var listenRequest = 0
    /// Goes up with every request to open the assistant; `shownAssistantRequest` is the last one shown.
    @ObservationIgnored private var assistantRequest = 0
    @ObservationIgnored private var shownAssistantRequest = 0
    /// Sheets and covers on screen, bottom first. The top one presents the assistant.
    private(set) var sheetHosts: [UUID] = []
    /// What is pushed in each tab. Deep links clear the tab they open.
    var todayPath = NavigationPath()
    var journalPath = NavigationPath()
    var chatPath: [ChatRoute] = []
    var notesPath: [NotesRoute] = []
    var notesSegment: NotesSegment = .notes
    private(set) var settingsResetCount = 0
    /// Goes up when all data is removed, so no tab keeps showing the last person's.
    private(set) var dataGeneration = 0
    /// A chat to open in the Chat tab.
    var openChatId: String?
    /// A plain-language message shown as a non-blocking banner (`aria-live="polite"` equivalent).
    var banner: Banner?

    struct Banner: Identifiable, Equatable {
        enum Kind: Equatable { case info, success, error }
        let id = UUID()
        var kind: Kind
        var message: String
    }

    @ObservationIgnored private var wired = false
    private static let bannerDuration: Duration = .seconds(4)

    /// Opens the assistant sheet (from the Talk button, widgets, Siri, Control Center…).
    func presentAssistant(listen: Bool = true) {
        assistantStartsListening = listen
        if listen { listenRequest += 1 }
        if !isAssistantPresented { assistantRequest += 1 }
        isAssistantPresented = true
    }

    func addSheetHost(_ id: UUID) {
        guard !sheetHosts.contains(id) else { return }
        sheetHosts.append(id)
    }

    func removeSheetHost(_ id: UUID) {
        // The assistant goes away with the sheet that was showing it. One asked for while that sheet
        // was closing ("Say it instead") hasn't been shown yet, and opens from the screen below.
        if sheetHosts.last == id, shownAssistantRequest == assistantRequest { isAssistantPresented = false }
        sheetHosts.removeAll { $0 == id }
    }

    func assistantDidAppear() { shownAssistantRequest = assistantRequest }

    /// Only the screen on top (`nil` is the tab bar) may present the assistant.
    func assistantBinding(for host: UUID?) -> Binding<Bool> {
        Binding(get: { self.isAssistantPresented && self.sheetHosts.last == host },
                set: { isPresented in
                    if !isPresented, self.sheetHosts.last == host { self.isAssistantPresented = false }
                })
    }

    func show(_ message: String, kind: Banner.Kind = .info) {
        let next = Banner(kind: kind, message: message)
        banner = next
        AccessibilityNotification.Announcement(message).post()
        // Info and success fade by themselves; errors stay until read.
        guard kind != .error else { return }
        Task { [weak self] in
            try? await Task.sleep(for: Self.bannerDuration)
            if self?.banner?.id == next.id { self?.banner = nil }
        }
    }

    /// Connects store changes to sync, notifications and widgets. Called once at launch.
    func wire(store: LeafyStore) {
        guard !wired else { return }
        wired = true
        store.onFailure = { [weak self] message in self?.show(message, kind: .error) }
        store.addObserver { [weak self] change in
            if change.origin == .local {
                SyncService.shared.scheduleSync(reason: "local change")
            }
            if change.origin == .wipe {
                self?.closeScreens()
                AssistantSession.shared.forgetEverything()
            }
            let scheduleRelevant: Set<SyncCollection> = [.reminders, .medications, .doseLogs, .appointments]
            if !change.collections.isDisjoint(with: scheduleRelevant) || change.origin == .wipe {
                NotificationScheduler.shared.reschedule(store: store)
            }
            WidgetBridge.shared.refresh(from: store)
        }
    }

    /// Leaves every pushed screen and rebuilds the tabs that show saved data.
    func closeScreens() {
        todayPath = NavigationPath()
        journalPath = NavigationPath()
        chatPath = []
        notesPath = []
        openChatId = nil
        dataGeneration += 1
    }

    // MARK: - Deep links

    /// `leafy://talk`, `leafy://type`, `leafy://today`, `leafy://journal[/section]`, `leafy://chat[/id]`,
    /// `leafy://notes[/reminders|memory]`, `leafy://memory`, `leafy://settings`; `leafy://auth…` goes to sign-in.
    func handle(url: URL) {
        guard url.scheme?.lowercased() == "leafy" else { return }
        let host = url.host?.lowercased() ?? ""
        let path = url.pathComponents.filter { $0 != "/" }
        switch host {
        case "talk", "listen":
            presentAssistant(listen: true)
        case "type", "assistant":
            presentAssistant(listen: false)
        case "today":
            todayPath = NavigationPath()
            selectedTab = .today
        case "journal":
            journalPath = NavigationPath()
            selectedTab = .journal
            if let first = path.first, let section = JournalSection(rawValue: first) { journalSection = section }
        case "chat":
            chatPath = []
            selectedTab = .chat
            openChatId = path.first
        case "notes", "memory":
            notesPath = []
            notesSegment = host == "memory" ? .memory : path.first.flatMap(NotesSegment.init(rawValue:)) ?? .notes
            selectedTab = .notes
        case "settings":
            settingsResetCount += 1
            selectedTab = .settings
        case let value where value.hasPrefix("auth") || value.hasPrefix("login"):
            SyncService.shared.handle(url: url)
        default:
            selectedTab = .today
        }
    }
}
