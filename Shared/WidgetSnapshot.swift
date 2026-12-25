import Foundation
import LeafyCore

/// Everything the widgets show, written by the app (`WidgetBridge`) to the App Group as
/// `widget-snapshot.json` and read by the widget extension. It carries the raw schedule for the
/// next day or so, so the widget can re-evaluate states at future timeline dates (a dose turns
/// "due", a reminder passes, the greeting changes) without the app running.
struct WidgetSnapshot: Codable, Hashable, Sendable {
    static let currentVersion = 1
    /// Upcoming doses shown in lists.
    static let upcomingLimit = 3

    enum DoseState: String, Codable, Hashable, Sendable {
        case upcoming, due, taken, skipped, notLogged

        var isOpen: Bool { self == .upcoming || self == .due || self == .notLogged }
    }

    enum LogStatus: String, Codable, Hashable, Sendable {
        case taken, skipped
    }

    struct Dose: Codable, Hashable, Sendable, Identifiable {
        var medicationId: String
        var name: String
        var dose: String
        var scheduledFor: Date
        /// What was logged (time-independent). nil = nothing logged yet.
        var logStatus: LogStatus?
        /// State as of the snapshot's evaluation date.
        var state: DoseState

        /// Same shape as `ScheduledDose.id`: `<medicationId>@<epoch ms>`.
        var id: String { "\(medicationId)@\(LeafyDates.epochMillis(scheduledFor))" }

        /// "Ondansetron 8 mg"
        var displayName: String { dose.isEmpty ? name : "\(name) \(dose)" }
    }

    struct ReminderItem: Codable, Hashable, Sendable, Identifiable {
        var id: String
        var text: String
        var dueAt: Date
        var isTimer: Bool
        var repeatsDaily: Bool
    }

    struct AppointmentItem: Codable, Hashable, Sendable, Identifiable {
        var id: String
        var title: String
        var provider: String
        var location: String
        var startsAt: Date
        var endsAt: Date?
        var firstQuestion: String?

        var effectiveEnd: Date { endsAt ?? startsAt.addingTimeInterval(60 * 60) }
    }

    struct Cue: Codable, Hashable, Sendable {
        var mood: LeafyMood
        var line: String
    }

    var version = WidgetSnapshot.currentVersion
    var name: String
    var greeting: String
    var cue: Cue
    var nextDose: Dose?
    var upcomingDoses: [Dose]
    var nextReminder: ReminderItem?
    var nextAppointment: AppointmentItem?
    var symptomCountToday: Int
    var updatedAt: Date

    // Inputs for re-evaluating at later timeline dates.
    var doses: [Dose]
    var reminders: [ReminderItem]
    var appointments: [AppointmentItem]
    /// The day `symptomCountToday` counts.
    var symptomDay: Date
    var recentSeverity: Int?
    var recentSeverityAt: Date?
    var sleepAtNight: Bool
    /// The moment derived fields were last evaluated for.
    var evaluatedAt: Date

    /// True when there is nothing scheduled at all (fresh install, or nothing set up yet).
    var isEmpty: Bool { doses.isEmpty && reminders.isEmpty && appointments.isEmpty }
}

// MARK: - Re-evaluation at a moment

extension WidgetSnapshot {
    /// How long ahead "upcoming" doses count (matches `DoseSchedule.upcoming`).
    static let upcomingHorizon: TimeInterval = 24 * 60 * 60
    /// Severity logged within this window shapes Leafy's mood.
    static let recentSeverityWindow: TimeInterval = 6 * 60 * 60

    static func state(of dose: Dose, at date: Date) -> DoseState {
        switch dose.logStatus {
        case .taken: return .taken
        case .skipped: return .skipped
        case nil: break
        }
        if date < dose.scheduledFor.addingTimeInterval(-DoseSchedule.dueLead) { return .upcoming }
        if date <= dose.scheduledFor.addingTimeInterval(DoseSchedule.graceAfter) { return .due }
        return .notLogged
    }

    /// A copy with every derived field (states, next items, greeting, Leafy's cue) evaluated at `date`.
    func resolved(at date: Date, calendar: Calendar = .current) -> WidgetSnapshot {
        var copy = self
        copy.evaluatedAt = date
        copy.doses = doses.map { dose in
            var next = dose
            next.state = Self.state(of: dose, at: date)
            return next
        }
        let limit = date.addingTimeInterval(Self.upcomingHorizon)
        let open = copy.doses
            .filter { $0.state == .due || ($0.state == .upcoming && $0.scheduledFor <= limit) }
            .sorted { ($0.scheduledFor, $0.name) < ($1.scheduledFor, $1.name) }
        copy.nextDose = open.first
        copy.upcomingDoses = Array(open.prefix(Self.upcomingLimit))

        copy.reminders = reminders
            .map { Self.advance($0, to: date, calendar: calendar) }
            .filter { $0.dueAt >= date }
            .sorted { $0.dueAt < $1.dueAt }
        copy.nextReminder = copy.reminders.first
        copy.nextAppointment = appointments
            .filter { $0.effectiveEnd >= date }
            .min { $0.startsAt < $1.startsAt }

        if !calendar.isDate(symptomDay, inSameDayAs: date) {
            copy.symptomDay = calendar.startOfDay(for: date)
            copy.symptomCountToday = 0
        }

        copy.greeting = LeafyCue.greeting(for: date, name: name, calendar: calendar)
        let cue = LeafyCue.pick(cueContext(for: copy, at: date, calendar: calendar), calendar: calendar)
        copy.cue = Cue(mood: cue.mood, line: cue.line)
        return copy
    }

    private func cueContext(for copy: WidgetSnapshot, at date: Date, calendar: Calendar) -> LeafyCue.Context {
        let today = copy.doses.filter { calendar.isDate($0.scheduledFor, inSameDayAs: date) }
        let severity: Int? = {
            guard let value = recentSeverity, let at = recentSeverityAt,
                  at <= date, date.timeIntervalSince(at) <= Self.recentSeverityWindow else { return nil }
            return value
        }()
        let appointmentToday = copy.appointments
            .first { calendar.isDate($0.startsAt, inSameDayAs: date) && $0.effectiveEnd >= date }
            .map { Appointment(id: $0.id, title: $0.title, provider: $0.provider, location: $0.location,
                               startsAt: $0.startsAt, endsAt: $0.endsAt) }
        return LeafyCue.Context(
            now: date, name: name, sleepAtNight: sleepAtNight,
            dueDoses: copy.doses.filter { $0.state == .due }.count,
            takenToday: today.filter { $0.state == .taken }.count,
            scheduledToday: today.count,
            recentSeverity: severity,
            appointmentToday: appointmentToday)
    }

    /// Daily reminders roll forward to their next occurrence at or after `date`.
    static func advance(_ item: ReminderItem, to date: Date, calendar: Calendar) -> ReminderItem {
        guard item.repeatsDaily, item.dueAt < date else { return item }
        var next = item
        let time = calendar.dateComponents([.hour, .minute, .second], from: item.dueAt)
        next.dueAt = calendar.nextDate(after: date, matching: time, matchingPolicy: .nextTime) ?? item.dueAt
        return next
    }

    /// The dose the "Taken" button is for. Only one that is due: after a tap the next dose takes its
    /// place on the widget, and a second tap must not mark tonight's dose as taken.
    var doseToMark: Dose? { nextDose?.state == .due ? nextDose : nil }

    /// Moments within `horizon` after `date` when something the widget shows changes.
    func timelineDates(after date: Date, horizon: TimeInterval = 24 * 60 * 60, limit: Int = 48,
                       calendar: Calendar = .current) -> [Date] {
        var moments: [Date] = []
        for dose in doses where dose.logStatus == nil {
            moments.append(dose.scheduledFor.addingTimeInterval(-DoseSchedule.dueLead))
            moments.append(dose.scheduledFor)
            moments.append(dose.scheduledFor.addingTimeInterval(DoseSchedule.graceAfter + 1))
        }
        for reminder in reminders {
            let next = Self.advance(reminder, to: date, calendar: calendar)
            moments.append(next.dueAt.addingTimeInterval(1))
        }
        for appointment in appointments {
            moments.append(calendar.startOfDay(for: appointment.startsAt))
            moments.append(appointment.startsAt)
            moments.append(appointment.effectiveEnd.addingTimeInterval(1))
        }
        if let at = recentSeverityAt { moments.append(at.addingTimeInterval(Self.recentSeverityWindow + 1)) }
        // Greeting and night boundaries for today and tomorrow.
        let startOfDay = calendar.startOfDay(for: date)
        for dayOffset in 0...1 {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: startOfDay) else { continue }
            moments.append(day)
            for hour in [5, 6, 12, 17, 22] {
                if let moment = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) {
                    moments.append(moment)
                }
            }
        }
        let end = date.addingTimeInterval(horizon)
        let unique = Set(moments.filter { $0 > date && $0 <= end })
        return Array(unique.sorted().prefix(limit))
    }

    /// The widget's optimistic update after "Taken": marks the dose logged and re-evaluates.
    func markingTaken(medicationId: String, scheduledFor: Date, now: Date = Date(),
                      calendar: Calendar = .current) -> WidgetSnapshot {
        var copy = self
        copy.doses = doses.map { dose in
            guard dose.medicationId == medicationId,
                  abs(dose.scheduledFor.timeIntervalSince(scheduledFor)) < 60 else { return dose }
            var next = dose
            next.logStatus = .taken
            return next
        }
        return copy.resolved(at: now, calendar: calendar)
    }
}

// MARK: - Leafy's pose for a mood

/// One still, readable pose per mood for widgets (they can't animate).
enum WidgetLeafyPose {
    static func pose(for mood: LeafyMood) -> String {
        switch mood {
        case .idle: return "smile"
        case .greeting: return "wave-hi"
        case .listening: return "smile"
        case .thinking: return "think-hmm"
        case .working: return "typing"
        case .searching: return "reading"
        case .speaking: return "happy"
        case .writing: return "writing-notes"
        case .success: return "thumbs-up"
        case .error: return "confused"
        case .confirm: return "think-question"
        case .clap: return "clap"
        case .notify: return "notification"
        case .caring: return "holding-heart"
        case .celebrate: return "confetti"
        case .sleeping: return "sleepy"
        case .yawning: return "yawn"
        case .dragging: return "surprised"
        case .dropped: return "relieved"
        }
    }

    /// Spoken description of Leafy for VoiceOver.
    static func label(for mood: LeafyMood) -> String {
        switch mood {
        case .sleeping: return "Leafy, resting"
        case .caring: return "Leafy, holding a heart"
        case .notify: return "Leafy, with a reminder"
        case .success: return "Leafy, giving a thumbs up"
        case .thinking: return "Leafy, thinking"
        default: return "Leafy, smiling"
        }
    }
}
