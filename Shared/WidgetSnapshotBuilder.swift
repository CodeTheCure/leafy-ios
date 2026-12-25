import Foundation
import LeafyCore

/// Pure construction of a `WidgetSnapshot` from records (used by the app's `WidgetBridge`, by
/// previews and by tests). No store access here, so it compiles into the widget extension too.
extension WidgetSnapshot {
    /// Most dose rows kept in the file (today + tomorrow is usually far fewer).
    static let doseLimit = 32
    static let reminderLimit = 6
    static let appointmentLimit = 3

    static func make(name: String, medications: [Medication], doseLogs: [DoseLog], reminders: [Reminder],
                     appointments: [Appointment], symptomLogs: [SymptomLog], sleepAtNight: Bool,
                     now: Date = Date(), calendar: Calendar = .current) -> WidgetSnapshot {
        let startOfToday = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? now.addingTimeInterval(86_400)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? now.addingTimeInterval(-86_400)
        let carried = DoseSchedule.doses(on: yesterday, medications: medications, logs: doseLogs, now: now, calendar: calendar)
            .filter { $0.state == .due }
        let scheduled = carried
            + DoseSchedule.doses(on: now, medications: medications, logs: doseLogs, now: now, calendar: calendar)
            + DoseSchedule.doses(on: tomorrow, medications: medications, logs: doseLogs, now: now, calendar: calendar)
        let doses = scheduled.prefix(doseLimit).map { dose in
            Dose(medicationId: dose.medicationId, name: dose.medicationName, dose: dose.dose,
                 scheduledFor: dose.scheduledFor, logStatus: logStatus(dose.state), state: .upcoming)
        }

        let reminderItems = reminders
            .filter(\.isPending)
            .map { reminder in
                ReminderItem(id: reminder.id, text: reminder.text, dueAt: reminder.nextDue(after: now, calendar: calendar),
                             isTimer: reminder.kind == .timer, repeatsDaily: reminder.repeatRule == .daily)
            }
            .filter { $0.dueAt >= now }
            .sorted { $0.dueAt < $1.dueAt }
            .prefix(reminderLimit)

        let appointmentItems = appointments
            .filter { ($0.endsAt ?? $0.startsAt.addingTimeInterval(3600)) >= now }
            .sorted { $0.startsAt < $1.startsAt }
            .prefix(appointmentLimit)
            .map { appointment in
                AppointmentItem(id: appointment.id, title: appointment.title, provider: appointment.provider,
                                location: appointment.location, startsAt: appointment.startsAt, endsAt: appointment.endsAt,
                                firstQuestion: appointment.questions
                                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                    .first { !$0.isEmpty })
            }

        let todaySymptoms = symptomLogs.filter { calendar.isDate($0.occurredAt, inSameDayAs: now) }
        let recent = symptomLogs.filter { $0.occurredAt <= now && now.timeIntervalSince($0.occurredAt) <= recentSeverityWindow }
        let worst = recent.max { ($0.severity, $0.occurredAt) < ($1.severity, $1.occurredAt) }

        let base = WidgetSnapshot(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            greeting: "",
            cue: Cue(mood: .idle, line: ""),
            nextDose: nil,
            upcomingDoses: [],
            nextReminder: nil,
            nextAppointment: nil,
            symptomCountToday: todaySymptoms.count,
            updatedAt: now,
            doses: Array(doses),
            reminders: Array(reminderItems),
            appointments: Array(appointmentItems),
            symptomDay: startOfToday,
            recentSeverity: worst?.severity,
            recentSeverityAt: worst?.occurredAt,
            sleepAtNight: sleepAtNight,
            evaluatedAt: now)
        return base.resolved(at: now, calendar: calendar)
    }

    private static func logStatus(_ state: ScheduledDose.State) -> LogStatus? {
        switch state {
        case .taken: return .taken
        case .skipped: return .skipped
        default: return nil
        }
    }

    /// Two snapshots show the same thing (ignores timestamps), so the widget needn't reload.
    func hasSameContent(as other: WidgetSnapshot) -> Bool {
        var lhs = self
        var rhs = other
        lhs.updatedAt = .distantPast
        rhs.updatedAt = .distantPast
        lhs.evaluatedAt = .distantPast
        rhs.evaluatedAt = .distantPast
        return lhs == rhs
    }
}

// MARK: - Placeholder and sample data (previews, widget gallery)

extension WidgetSnapshot {
    /// Shown while the widget loads and before the app has written anything.
    static func placeholder(now: Date = Date(), calendar: Calendar = .current) -> WidgetSnapshot {
        make(name: "", medications: [], doseLogs: [], reminders: [], appointments: [], symptomLogs: [],
             sleepAtNight: false, now: now, calendar: calendar)
    }

    /// Invented demo content for the widget gallery and previews.
    static func sample(now: Date = Date(), calendar: Calendar = .current) -> WidgetSnapshot {
        let startOfToday = calendar.startOfDay(for: now)
        func at(_ dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            let day = calendar.date(byAdding: .day, value: dayOffset, to: startOfToday) ?? startOfToday
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        }
        // A dose a little ahead of now so the sample always shows something due.
        let soon = now.addingTimeInterval(40 * 60)
        let clock = LeafyDates.clockString(soon, calendar: calendar)
        let ondansetron = Medication(id: "sample-ondansetron", name: "Ondansetron", dose: "8 mg", form: "tablet",
                                     schedule: MedicationSchedule(times: ["08:00", clock]),
                                     createdAt: at(-30, 9))
        let vitaminD = Medication(id: "sample-vitamin-d", name: "Vitamin D", dose: "1000 IU",
                                  schedule: MedicationSchedule(times: ["12:30"]), createdAt: at(-30, 9))
        let logs = DoseSchedule.times(for: ondansetron, on: now, calendar: calendar)
            .filter { $0 < now.addingTimeInterval(-DoseSchedule.dueLead) }
            .map { DoseLog(medicationId: ondansetron.id, scheduledFor: $0, takenAt: $0) }
        let reminder = Reminder(id: "sample-water", text: "Drink a glass of water", dueAt: now.addingTimeInterval(90 * 60))
        let appointment = Appointment(id: "sample-visit", title: "Oncology follow-up", provider: "Dr. Rao",
                                      location: "City Cancer Center", startsAt: at(2, 10, 30), endsAt: at(2, 11, 15),
                                      questions: ["Is the tingling in my fingers expected?"])
        let symptom = SymptomLog(symptom: "Fatigue", severity: 3, occurredAt: now.addingTimeInterval(-3 * 3600))
        return make(name: "Sam", medications: [ondansetron, vitaminD], doseLogs: logs, reminders: [reminder],
                    appointments: [appointment], symptomLogs: [symptom], sleepAtNight: false, now: now, calendar: calendar)
    }
}
