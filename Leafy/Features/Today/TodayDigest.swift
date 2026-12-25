import Foundation
import LeafyCore

/// The one next thing to do, for calm mode and the top of Today.
enum TodayNextThing: Hashable {
    case dose(ScheduledDose)
    case reminder(Reminder)
    case appointment(Appointment)

    var time: Date {
        switch self {
        case .dose(let dose): return dose.scheduledFor
        case .reminder(let reminder): return reminder.dueAt
        case .appointment(let appointment): return appointment.startsAt
        }
    }
}

/// Everything Today shows, computed from a store snapshot at one moment. Pure and unit-tested.
struct TodayDigest {
    static let reminderHorizon: TimeInterval = 24 * 60 * 60
    static let maxDoses = 4
    static let maxReminders = 5

    var now: Date
    /// Due doses first, then upcoming ones within a day.
    var upcomingDoses: [ScheduledDose]
    /// Today's doses whose window has passed with nothing logged. They can still be marked.
    var missedDoses: [ScheduledDose]
    var dueCount: Int
    var takenToday: Int
    var skippedToday: Int
    var scheduledToday: Int
    var nextAppointment: Appointment?
    var appointmentToday: Appointment?
    var todaysSymptoms: [SymptomLog]
    var recentSeverity: Int?
    /// Pending reminders that are overdue or due within a day, soonest first.
    var reminders: [Reminder]
    var hasMedications: Bool
    var isBrandNew: Bool
    var nextThing: TodayNextThing?

    static func make(medications: [Medication], doseLogs: [DoseLog], symptoms: [SymptomLog],
                     appointments: [Appointment], reminders: [Reminder], now: Date,
                     calendar: Calendar = .current) -> TodayDigest {
        let upcoming = DoseSchedule.upcoming(from: now, medications: medications, logs: doseLogs, calendar: calendar)
        let today = DoseSchedule.doses(on: now, medications: medications.filter(\.active), logs: doseLogs, now: now,
                                       calendar: calendar)
        let next = appointments
            .filter { ($0.endsAt ?? $0.startsAt.addingTimeInterval(3600)) >= now }
            .min { $0.startsAt < $1.startsAt }
        let appointmentToday = next.flatMap { calendar.isDate($0.startsAt, inSameDayAs: now) ? $0 : nil }
        let pending = reminders
            .filter { $0.isPending && $0.dueAt <= now.addingTimeInterval(reminderHorizon) }
            .sorted { $0.dueAt < $1.dueAt }
        let todaysSymptoms = symptoms
            .filter { calendar.isDate($0.occurredAt, inSameDayAs: now) && $0.occurredAt <= now.addingTimeInterval(60) }
            .sorted { $0.occurredAt > $1.occurredAt }

        var digest = TodayDigest(
            now: now,
            upcomingDoses: upcoming,
            missedDoses: today.filter { $0.state == .notLogged },
            dueCount: upcoming.filter { $0.state == .due }.count,
            takenToday: today.filter { $0.state == .taken }.count,
            skippedToday: today.filter { $0.state == .skipped }.count,
            scheduledToday: today.count,
            nextAppointment: next,
            appointmentToday: appointmentToday,
            todaysSymptoms: todaysSymptoms,
            recentSeverity: SymptomInsights.recentHighest(symptoms, now: now),
            reminders: Array(pending.prefix(maxReminders)),
            hasMedications: medications.contains(where: \.active),
            isBrandNew: medications.isEmpty && appointments.isEmpty && symptoms.isEmpty && reminders.isEmpty,
            nextThing: nil)
        digest.nextThing = digest.pickNextThing(calendar: calendar)
        return digest
    }

    /// Due doses win; otherwise the earliest of the next dose, the next reminder (within a day) and
    /// the next appointment (within a day).
    func pickNextThing(calendar: Calendar = .current) -> TodayNextThing? {
        if let due = upcomingDoses.first(where: { $0.state == .due }) { return .dose(due) }
        var candidates: [TodayNextThing] = []
        if let missed = missedDoses.first { candidates.append(.dose(missed)) }
        if let dose = upcomingDoses.first { candidates.append(.dose(dose)) }
        if let reminder = reminders.first { candidates.append(.reminder(reminder)) }
        if let appointment = nextAppointment, appointment.startsAt <= now.addingTimeInterval(Self.reminderHorizon) {
            candidates.append(.appointment(appointment))
        }
        return candidates.min { $0.time < $1.time }
    }

    func cueContext(name: String, sleepAtNight: Bool) -> LeafyCue.Context {
        LeafyCue.Context(now: now, name: name, sleepAtNight: sleepAtNight, dueDoses: dueCount, takenToday: takenToday,
                         scheduledToday: scheduledToday, recentSeverity: recentSeverity,
                         appointmentToday: appointmentToday)
    }

    /// Today's doses, and any earlier one still due, can be marked from Today.
    func canLog(_ dose: ScheduledDose, calendar: Calendar = .current) -> Bool {
        dose.state == .due || calendar.isDate(dose.scheduledFor, inSameDayAs: now)
    }

    /// The calm card shows one dose at a time in the same place, so a second tap must not reach one that
    /// isn't due yet. The Journal can still log it early.
    func canLogAsNext(_ dose: ScheduledDose, calendar: Calendar = .current) -> Bool {
        dose.state != .upcoming && canLog(dose, calendar: calendar)
    }

    /// The rows of the doses card: what was missed today, then what is due and coming up.
    var doseRows: [ScheduledDose] { missedDoses + upcomingDoses.prefix(Self.maxDoses) }

    /// Every dose scheduled today is taken or skipped.
    var allDosesLogged: Bool { scheduledToday > 0 && takenToday + skippedToday >= scheduledToday }
}

/// Short, human time words for Today rows.
enum TodayWording {
    /// "8:00 PM", "Tomorrow 8:00 AM", or "Fri 28 Nov, 10:30 AM".
    static func when(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow \(time)"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday \(time)"
        }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
    }

    /// "Today", "Tomorrow", "Yesterday" or "Thursday 27 November".
    static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    static func doseState(_ dose: ScheduledDose) -> String {
        switch dose.state {
        case .due: return "Due now"
        case .upcoming: return "Coming up"
        case .taken: return "Taken"
        case .skipped: return "Skipped"
        case .notLogged: return "Not logged"
        }
    }
}
