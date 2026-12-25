import Foundation
import LeafyCore

enum NotificationRepeat: Hashable, Sendable {
    case none, daily, weekly
}

/// Why this mix of triggers: a repeating trigger keeps coming when Leafy is never opened, but it
/// can't skip one day or wait for a start date. So a time of day is one daily trigger when nothing is
/// in the way. When the next one must be skipped (already logged, or before the start), that weekday
/// gets a one-off for the week after and the other weekdays keep repeating by themselves. The next
/// time Leafy reschedules, it goes back to the plain daily trigger.
extension NotificationPlan {
    static let clockKey = "clock"
    /// Every-few-hours reminders are planned this far ahead.
    static let hourlyHorizon: TimeInterval = 48 * 60 * 60
    static let hourlyLimit = 12
    private static let week = 7

    struct Slot: Hashable {
        var date: Date
        var repeats: NotificationRepeat
        /// Calendar weekday (1 = Sunday) for the weekly and one-off pieces of a split daily time.
        var weekday: Int
    }

    static func slots(hour: Int, minute: Int, weekdays: [Int], notBefore: Date, now: Date, calendar: Calendar,
                      isLogged: (Date) -> Bool = { _ in false }) -> [Slot] {
        let slots = weekdays.sorted().compactMap { weekday -> Slot? in
            let match = DateComponents(hour: hour, minute: minute, second: 0, weekday: weekday)
            let startsAfter = max(now, notBefore.addingTimeInterval(-1))
            guard let next = calendar.nextDate(after: now, matching: match, matchingPolicy: .nextTime),
                  let first = calendar.nextDate(after: startsAfter, matching: match, matchingPolicy: .nextTime)
            else { return nil }
            if isLogged(next) {
                guard let later = calendar.date(byAdding: .day, value: week, to: next) else { return nil }
                return Slot(date: max(later, first), repeats: .none, weekday: weekday)
            }
            return Slot(date: first, repeats: first == next ? .weekly : .none, weekday: weekday)
        }
        let everyDay = slots.count == week && slots.allSatisfy { $0.repeats == .weekly }
        guard everyDay, let soonest = slots.min(by: { $0.date < $1.date }) else { return slots }
        return [Slot(date: soonest.date, repeats: .daily, weekday: soonest.weekday)]
    }

    // MARK: Doses

    static func doseNotifications(medications: [Medication], logs: [DoseLog], now: Date,
                                  calendar: Calendar) -> [PlannedNotification] {
        medications.filter(\.active).flatMap { medication -> [PlannedNotification] in
            let name = [medication.name, medication.dose].filter { !$0.isEmpty }.joined(separator: " ")
            let instructions = medication.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
            let started = medication.startedOn.flatMap { LeafyDates.date(fromDay: $0, calendar: calendar) }
            let weekdays: [Int]
            switch medication.schedule.days {
            case .daily: weekdays = Array(1...week)
            case .weekdays(let days): weekdays = days.map { $0 + 1 }
            }
            let medicationLogs = logs.filter { $0.medicationId == medication.id }
            func isLogged(_ date: Date) -> Bool {
                DoseSchedule.doses(on: date, medications: [medication], logs: medicationLogs, now: now, calendar: calendar)
                    .contains { $0.scheduledFor == date && $0.logId != nil }
            }
            return Set(medication.schedule.times).sorted().flatMap { time -> [PlannedNotification] in
                guard let clock = LeafyDates.clock(time) else { return [] }
                let times = slots(hour: clock.hour, minute: clock.minute, weekdays: weekdays,
                                  notBefore: started ?? now, now: now, calendar: calendar, isLogged: isLogged)
                return times.map { slot in
                    var info = [NotificationIds.Info.kind: "dose", NotificationIds.Info.medicationId: medication.id]
                    let base = "\(NotificationIds.prefix)dose.\(medication.id)#\(time)"
                    let id: String
                    switch slot.repeats {
                    case .daily: id = base
                    case .weekly: id = "\(base).w\(slot.weekday)"
                    case .none: id = NotificationIds.dose(medicationId: medication.id, scheduledFor: slot.date)
                    }
                    if slot.repeats == .none {
                        info[NotificationIds.Info.scheduledFor] = String(LeafyDates.epochMillis(slot.date))
                    } else {
                        info[clockKey] = time
                    }
                    return PlannedNotification(
                        id: id, kind: .dose, title: "Time for \(name)",
                        body: instructions.isEmpty ? "Tap Taken once you've had it." : instructions,
                        fireDate: slot.date, repeats: slot.repeats, categoryId: NotificationIds.Category.dose,
                        threadId: "leafy.doses", userInfo: info)
                }
            }
        }
    }

    // MARK: Repeating reminders

    static func repeatingReminderNotifications(_ reminder: Reminder, title: String, info: [String: String], now: Date,
                                               calendar: Calendar) -> [PlannedNotification] {
        func item(_ suffix: String, _ date: Date, _ repeats: NotificationRepeat, _ body: String) -> PlannedNotification {
            PlannedNotification(id: NotificationIds.reminder(reminder.id) + suffix, kind: .reminder, title: title,
                                body: body, fireDate: date, repeats: repeats,
                                categoryId: NotificationIds.Category.reminder, threadId: "leafy.reminders", userInfo: info)
        }
        if reminder.repeatRule == .hours {
            return hourlyTimes(reminder, now: now, calendar: calendar).enumerated().map { index, date in
                item(index == 0 ? "" : ".next\(index)", date, .none, "Set for \(clock(date)).")
            }
        }
        let parts = calendar.dateComponents([.hour, .minute, .weekday], from: reminder.dueAt)
        guard let hour = parts.hour, let minute = parts.minute, let dueWeekday = parts.weekday else { return [] }
        let isWeekly = reminder.repeatRule == .weekly
        let body = isWeekly ? "Every week at \(clock(reminder.dueAt))." : "Every day at \(clock(reminder.dueAt))."
        return slots(hour: hour, minute: minute, weekdays: isWeekly ? [dueWeekday] : Array(1...week),
                     notBefore: reminder.dueAt, now: now, calendar: calendar)
            .map { slot in
                let split = !isWeekly && slot.repeats != .daily
                return item(split ? ".w\(slot.weekday)" : "", slot.date, slot.repeats, body)
            }
    }

    private static func hourlyTimes(_ reminder: Reminder, now: Date, calendar: Calendar) -> [Date] {
        var times: [Date] = []
        var next = reminder.nextDue(after: now, calendar: calendar)
        let end = max(now, next).addingTimeInterval(hourlyHorizon)
        while next > now, next <= end, times.count < hourlyLimit {
            times.append(next)
            next = reminder.nextDue(after: next, calendar: calendar)
            if next <= (times.last ?? now) { break }
        }
        return times
    }
}
