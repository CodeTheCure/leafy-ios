import Foundation
import LeafyCore

/// One local notification Leafy wants pending.
struct PlannedNotification: Hashable, Sendable, Identifiable {
    enum Kind: String, Hashable, Sendable {
        case reminder, timer, dose, appointment
    }

    /// Stable identifier, so rescheduling replaces rather than duplicates.
    var id: String
    var kind: Kind
    var title: String
    var body: String
    /// Next time it fires (for repeating ones, the next occurrence).
    var fireDate: Date
    /// Daily and weekly ones keep coming even if Leafy is never opened.
    var repeats: NotificationRepeat = .none
    /// A fixed moment (timers, one-off reminders, appointments) stays put when the time zone changes;
    /// doses follow the wall clock.
    var isFixedMoment = false
    var categoryId: String
    var threadId: String
    var userInfo: [String: String]

    var repeatsDaily: Bool { repeats == .daily }

    /// Content fingerprint: unchanged notifications are left alone when rescheduling. Repeating
    /// ones use only the time of day, so their next date moving on doesn't force a re-add.
    var signature: String {
        let info = userInfo.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        let when: String
        switch repeats {
        case .none: when = String(LeafyDates.epochMillis(fireDate))
        case .daily: when = "daily@" + LeafyDates.clockString(fireDate)
        case .weekly:
            when = "weekly@\(Calendar.current.component(.weekday, from: fireDate))@" + LeafyDates.clockString(fireDate)
        }
        return [id, kind.rawValue, title, body, when, categoryId, info].joined(separator: "|")
    }
}

/// Pure planning of every pending notification from the person's records. No side effects, so
/// the rules are unit-tested; `NotificationScheduler` applies the result.
enum NotificationPlan {
    /// iOS keeps at most 64 pending requests; leave room for snoozes.
    static let cap = 60
    static let appointmentLead: TimeInterval = 60 * 60
    static let eveningBeforeHour = 19
    static let snoozeInterval: TimeInterval = 10 * 60

    static func build(reminders: [Reminder], medications: [Medication], doseLogs: [DoseLog],
                      appointments: [Appointment], now: Date, calendar: Calendar = .current) -> [PlannedNotification] {
        let all = reminderNotifications(reminders, now: now, calendar: calendar)
            + doseNotifications(medications: medications, logs: doseLogs, now: now, calendar: calendar)
            + appointmentNotifications(appointments, now: now, calendar: calendar)
        return capped(all, now: now)
    }

    /// Keeps the most useful `cap`: timers and anything due within a day, then the repeating ones
    /// (they cover every later day), then the rest. Returned in time order.
    static func capped(_ all: [PlannedNotification], now: Date) -> [PlannedNotification] {
        let soon = now.addingTimeInterval(24 * 60 * 60)
        func rank(_ item: PlannedNotification) -> Int {
            if item.kind == .timer || (item.repeats == .none && item.fireDate <= soon) { return 0 }
            return item.repeats == .none ? 2 : 1
        }
        let kept = all.sorted { (rank($0), $0.fireDate, $0.id) < (rank($1), $1.fireDate, $1.id) }.prefix(cap)
        return kept.sorted { ($0.fireDate, $0.id) < ($1.fireDate, $1.id) }
    }

    /// Reminders and timers that won't go off again, whose time has passed but are still marked scheduled.
    static func expiredReminders(_ reminders: [Reminder], now: Date) -> [Reminder] {
        reminders.filter { $0.isPending && !$0.isRepeating && $0.dueAt <= now }
    }

    // MARK: Reminders and timers

    static func reminderNotifications(_ reminders: [Reminder], now: Date, calendar: Calendar) -> [PlannedNotification] {
        reminders.filter(\.isPending).flatMap { reminder -> [PlannedNotification] in
            let text = reminder.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if reminder.kind == .timer {
                guard reminder.dueAt > now else { return [] }
                return [PlannedNotification(
                    id: NotificationIds.timer(reminder.id), kind: .timer, title: "Timer done",
                    body: text.isEmpty ? "Your timer has finished." : text,
                    fireDate: reminder.dueAt, isFixedMoment: true, categoryId: NotificationIds.Category.timer,
                    threadId: "leafy.reminders",
                    userInfo: [NotificationIds.Info.kind: "timer", NotificationIds.Info.recordId: reminder.id])]
            }
            let title = text.isEmpty ? "Reminder" : "Reminder: \(text)"
            let info = [NotificationIds.Info.kind: "reminder", NotificationIds.Info.recordId: reminder.id]
            if reminder.isRepeating {
                return repeatingReminderNotifications(reminder, title: title, info: info, now: now, calendar: calendar)
            }
            guard reminder.dueAt > now else { return [] }
            return [PlannedNotification(
                id: NotificationIds.reminder(reminder.id), kind: .reminder, title: title,
                body: "Set for \(clock(reminder.dueAt)).",
                fireDate: reminder.dueAt, isFixedMoment: true, categoryId: NotificationIds.Category.reminder,
                threadId: "leafy.reminders", userInfo: info)]
        }
    }

    // MARK: Appointments

    static func appointmentNotifications(_ appointments: [Appointment], now: Date,
                                         calendar: Calendar) -> [PlannedNotification] {
        appointments.flatMap { appointment -> [PlannedNotification] in
            var result: [PlannedNotification] = []
            let info = [NotificationIds.Info.kind: "appointment", NotificationIds.Info.recordId: appointment.id]
            let time = clock(appointment.startsAt)
            let place = [appointment.provider, appointment.location]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
            let hourBefore = appointment.startsAt.addingTimeInterval(-appointmentLead)
            if hourBefore > now {
                result.append(PlannedNotification(
                    id: NotificationIds.appointmentHour(appointment.id), kind: .appointment,
                    title: "\(appointment.title) in 1 hour",
                    body: place.isEmpty ? "At \(time)." : "At \(time), \(place).",
                    fireDate: hourBefore, isFixedMoment: true, categoryId: NotificationIds.Category.appointment,
                    threadId: "leafy.appointments", userInfo: info))
            }
            let dayBefore = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: appointment.startsAt))
            if let dayBefore,
               let evening = calendar.date(bySettingHour: eveningBeforeHour, minute: 0, second: 0, of: dayBefore),
               evening > now, evening < hourBefore {
                let question = appointment.questions
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first { !$0.isEmpty }
                let body = question.map { "A question to ask: \($0)" }
                    ?? "Leafy can help you list questions to ask."
                result.append(PlannedNotification(
                    id: NotificationIds.appointmentEvening(appointment.id), kind: .appointment,
                    title: "Tomorrow: \(appointment.title) at \(time)", body: body,
                    fireDate: evening, isFixedMoment: true, categoryId: NotificationIds.Category.appointment,
                    threadId: "leafy.appointments", userInfo: info))
            }
            return result
        }
    }

    // MARK: Helpers

    static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}
