import Foundation
import LeafyCore

/// Notification identifiers, categories and action ids, shared by the app (planner, scheduler,
/// delegate) and the widget extension (which clears a dose's notifications after "Taken").
enum NotificationIds {
    static let prefix = "leafy."
    static let snoozePrefix = "leafy.snooze."

    static func reminder(_ id: String) -> String { "leafy.reminder.\(id)" }
    static func timer(_ id: String) -> String { "leafy.timer.\(id)" }
    static func dose(medicationId: String, scheduledFor: Date) -> String {
        "leafy.dose.\(medicationId)@\(LeafyDates.epochMillis(scheduledFor))"
    }
    static func appointmentHour(_ id: String) -> String { "leafy.appointment.\(id).hour" }
    static func appointmentEvening(_ id: String) -> String { "leafy.appointment.\(id).evening" }
    /// A snoozed copy of `original` ("leafy.dose.x@1" → "leafy.snooze.dose.x@1").
    static func snooze(of original: String) -> String {
        let base = original.hasPrefix(snoozePrefix) ? String(original.dropFirst(snoozePrefix.count))
            : original.hasPrefix(prefix) ? String(original.dropFirst(prefix.count)) : original
        return snoozePrefix + base
    }

    enum Category {
        static let dose = "leafy.category.dose"
        static let reminder = "leafy.category.reminder"
        static let timer = "leafy.category.timer"
        static let appointment = "leafy.category.appointment"
    }

    enum Action {
        static let taken = "leafy.action.taken"
        static let snooze = "leafy.action.snooze"
        static let done = "leafy.action.done"
        static let open = "leafy.action.open"
    }

    enum Info {
        static let kind = "kind"
        static let recordId = "recordId"
        static let medicationId = "medicationId"
        static let scheduledFor = "scheduledFor"
        static let signature = "signature"
        static let snoozed = "snoozed"
    }
}
