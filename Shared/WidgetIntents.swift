import AppIntents
import Foundation
import UserNotifications
import WidgetKit

/// Hooks the app sets at launch (`NotificationScheduler.configure()`), so intents compiled into
/// both targets can reach app-only code. In the widget process they stay nil.
enum IntentBridge {
    /// Presents the assistant; `true` = start listening.
    @MainActor static var openAssistant: ((_ listen: Bool) -> Void)?
    /// Logs a dose as taken for a scheduled time and waits until reminders, widgets and the Live
    /// Activity have caught up (the app may be suspended right after an intent returns).
    @MainActor static var markDoseTaken: ((_ medicationId: String, _ scheduledFor: Date) async -> Void)?
}

/// "Talk to Leafy" from a widget button or the Control Center control: opens Leafy listening.
struct OpenLeafyAssistantIntent: AppIntent {
    static let title: LocalizedStringResource = "Talk to Leafy"
    static let description: IntentDescription? = IntentDescription("Opens Leafy, ready to listen.")
    static let openAppWhenRun: Bool = true
    /// Siri and Shortcuts use `TalkToLeafyIntent`; this one backs widgets and controls.
    static let isDiscoverable: Bool = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        if let open = IntentBridge.openAssistant {
            open(true)
        } else {
            // Cold launch, or running in the widget process: the app picks this up when it opens.
            WidgetInbox.requestOpenAssistant()
        }
        return .result()
    }
}

/// "Taken" on the next-dose widget and Live Activity. A `LiveActivityIntent` runs in the app's process
/// (a plain `AppIntent` on a widget would run in the widget's), so the dose is logged, today's
/// reminder is cancelled and everything on screen catches up without opening Leafy.
struct MarkDoseTakenIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Mark dose taken"
    static let description: IntentDescription? = IntentDescription("Logs a scheduled dose as taken.")
    static let isDiscoverable: Bool = false

    @Parameter(title: "Medication")
    var medicationId: String

    @Parameter(title: "Scheduled time")
    var scheduledFor: Date

    init() {}

    init(medicationId: String, scheduledFor: Date) {
        self.medicationId = medicationId
        self.scheduledFor = scheduledFor
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await WidgetDoseAction.markTaken(medicationId: medicationId, scheduledFor: scheduledFor)
        return .result()
    }
}

enum WidgetDoseAction {
    @MainActor
    static func markTaken(medicationId: String, scheduledFor: Date, now: Date = Date()) async {
        if let log = IntentBridge.markDoseTaken {
            await log(medicationId, scheduledFor)
            return
        }
        // Not in the app after all: queue the log for it, show it taken at once, and clear this dose's
        // pending, snoozed and delivered notifications so they don't nag about a taken dose.
        WidgetInbox.append(.markDoseTaken(medicationId: medicationId, scheduledFor: scheduledFor, at: now))
        WidgetSnapshotStore.markDoseTaken(medicationId: medicationId, scheduledFor: scheduledFor, now: now)
        WidgetCenter.shared.reloadAllTimelines()
        let doseId = NotificationIds.dose(medicationId: medicationId, scheduledFor: scheduledFor)
        let ids = [doseId, NotificationIds.snooze(of: doseId)]
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }
}
