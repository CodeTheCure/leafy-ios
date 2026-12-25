import Foundation

/// One scheduled dose of one medication at one local time, with what (if anything) was logged.
public struct ScheduledDose: Hashable, Sendable, Identifiable {
    public enum State: String, Hashable, Sendable {
        /// Not yet due.
        case upcoming
        /// Due now (within the grace window) and not logged.
        case due
        case taken
        case skipped
        /// Past the grace window with nothing logged. Shown gently as "Not logged".
        case notLogged
    }

    public var medicationId: String
    public var medicationName: String
    public var dose: String
    public var scheduledFor: Date
    public var state: State
    public var logId: String?

    public init(medicationId: String, medicationName: String, dose: String, scheduledFor: Date, state: State,
                logId: String? = nil) {
        self.medicationId = medicationId
        self.medicationName = medicationName
        self.dose = dose
        self.scheduledFor = scheduledFor
        self.state = state
        self.logId = logId
    }

    /// Stable across launches: `<medicationId>@<epoch ms>`.
    public var id: String { "\(medicationId)@\(LeafyDates.epochMillis(scheduledFor))" }

    public var isOpen: Bool { state == .upcoming || state == .due || state == .notLogged }
}

/// Pure medication-schedule math shared by Today, Journal, notifications and widgets.
public enum DoseSchedule {
    /// A dose counts as "due" from 60 minutes before to 2 hours after its time.
    public static let dueLead: TimeInterval = 60 * 60
    public static let graceAfter: TimeInterval = 2 * 60 * 60
    /// A log without a `scheduledFor` counts for a dose it was taken up to this long after, or up to
    /// `dueLead` before. An extra dose hours early is not the next one.
    public static let looseMatchWindow: TimeInterval = 3 * 60 * 60
    /// Logs and schedule times this close are the same dose.
    public static let sameDoseTolerance: TimeInterval = 60
    /// A log saved for a time that is no longer on the schedule (after flying to another time zone, or
    /// changing the medicine's times) counts for the nearest dose, if that is less than half a day away.
    public static let movedDoseWindow: TimeInterval = 12 * 60 * 60
    /// The same for a log older than the last change to the medicine: its times may have been edited, and
    /// a new time further away than this is a different dose, not the one already taken.
    public static let editedDoseWindow: TimeInterval = 3 * 60 * 60

    /// Local times a medication is due on `day` (any moment within the day).
    public static func times(for medication: Medication, on day: Date, calendar: Calendar = .current) -> [Date] {
        let startOfDay = calendar.startOfDay(for: day)
        return clockTimes(for: medication, on: day, calendar: calendar)
            .filter { isInUse(medication, at: $0) && hasStarted(medication, by: startOfDay, calendar: calendar) }
    }

    /// The schedule's times on `day`, whether or not the medicine was in use yet.
    private static func clockTimes(for medication: Medication, on day: Date, calendar: Calendar) -> [Date] {
        let startOfDay = calendar.startOfDay(for: day)
        let weekday = calendar.component(.weekday, from: startOfDay) - 1
        guard medication.schedule.days.includes(weekday: weekday) else { return [] }
        return medication.schedule.times
            .compactMap(LeafyDates.clock)
            .compactMap { calendar.date(bySettingHour: $0.hour, minute: $0.minute, second: 0, of: startOfDay) }
            .sorted()
    }

    private static func hasStarted(_ medication: Medication, by startOfDay: Date, calendar: Calendar) -> Bool {
        guard let started = medication.startedOn.flatMap({ LeafyDates.date(fromDay: $0, calendar: calendar) })
        else { return true }
        return startOfDay >= calendar.startOfDay(for: started)
    }

    /// Without a start date, nothing was due before the medicine was added. A stopped medicine keeps
    /// its history up to when it was stopped: records have no stop date (and the Mac would drop one),
    /// so an inactive medicine's `updatedAt` stands in for it.
    static func isInUse(_ medication: Medication, at time: Date) -> Bool {
        if medication.startedOn == nil, time < medication.createdAt { return false }
        return medication.active || time <= medication.updatedAt
    }

    /// Every scheduled dose on `day`, matched against logs.
    public static func doses(on day: Date, medications: [Medication], logs: [DoseLog], now: Date,
                             calendar: Calendar = .current) -> [ScheduledDose] {
        var result: [ScheduledDose] = []
        for medication in medications {
            let medLogs = logs.filter { $0.medicationId == medication.id }
            let times = times(for: medication, on: day, calendar: calendar)
            let matched = matchLogs(for: medication, times: times, logs: medLogs, calendar: calendar)
            for (time, log) in zip(times, matched) {
                let state = state(for: time, log: log, now: now)
                // A stopped medicine is history only: it is never due or coming up.
                if !medication.active, state == .due || state == .upcoming { continue }
                result.append(ScheduledDose(
                    medicationId: medication.id, medicationName: medication.name, dose: medication.dose,
                    scheduledFor: time, state: state, logId: log?.id))
            }
        }
        return result.sorted { ($0.scheduledFor, $0.medicationName) < ($1.scheduledFor, $1.medicationName) }
    }

    /// Doses due now (including last night's, still inside the window), then upcoming ones within `horizon`.
    public static func upcoming(from now: Date, medications: [Medication], logs: [DoseLog],
                                horizon: TimeInterval = 24 * 60 * 60, calendar: Calendar = .current) -> [ScheduledDose] {
        let today = doses(on: now, medications: medications, logs: logs, now: now, calendar: calendar)
        let tomorrowDate = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
        let tomorrow = doses(on: tomorrowDate, medications: medications, logs: logs, now: now, calendar: calendar)
        let yesterdayDate = calendar.date(byAdding: .day, value: -1, to: now) ?? now.addingTimeInterval(-86_400)
        let carried = doses(on: yesterdayDate, medications: medications, logs: logs, now: now, calendar: calendar)
            .filter { $0.state == .due }
        let limit = now.addingTimeInterval(horizon)
        return carried + (today + tomorrow).filter { dose in
            switch dose.state {
            case .due: return true
            case .upcoming: return dose.scheduledFor <= limit
            default: return false
            }
        }
    }

    /// The single next dose to take (due first, then the soonest upcoming).
    public static func next(from now: Date, medications: [Medication], logs: [DoseLog],
                            calendar: Calendar = .current) -> ScheduledDose? {
        upcoming(from: now, medications: medications, logs: logs, calendar: calendar).first
    }

    static func state(for time: Date, log: DoseLog?, now: Date) -> ScheduledDose.State {
        if let log { return log.status == .skipped ? .skipped : .taken }
        if now < time.addingTimeInterval(-dueLead) { return .upcoming }
        if now <= time.addingTimeInterval(graceAfter) { return .due }
        return .notLogged
    }

    /// Whether this dose is logged, by the same rules Today and the Journal use.
    public static func isLogged(_ medication: Medication, scheduledFor time: Date, logs: [DoseLog],
                                calendar: Calendar = .current) -> Bool {
        let own = logs.filter { $0.medicationId == medication.id }
        if own.contains(where: { isSaved($0, for: time) }) { return true }
        // A reminder from before a flight has a time that isn't on the schedule here.
        let dose = nearestDose(to: time, of: medication, recordedAt: time, calendar: calendar) ?? time
        return doses(on: dose, medications: [medication], logs: own, now: dose, calendar: calendar)
            .contains { $0.logId != nil && abs($0.scheduledFor.timeIntervalSince(dose)) < sameDoseTolerance }
    }

    /// The log for each of `times`: first the one saved for that very time, then one whose own time is
    /// no longer on the schedule, then one saved without a time but taken close by. Each log counts once.
    static func matchLogs(for medication: Medication, times: [Date], logs: [DoseLog], calendar: Calendar) -> [DoseLog?] {
        var used = Set<String>()
        func claim(_ log: DoseLog?) -> DoseLog? {
            if let log { used.insert(log.id) }
            return log
        }
        let exact = times.map { time in claim(logs.first { !used.contains($0.id) && isSaved($0, for: time) }) }
        guard exact.contains(where: { $0 == nil }) else { return exact }
        let moved = movedLogs(for: medication, near: times, logs: logs, calendar: calendar)
        let withMoved = zip(times, exact).map { time, log in
            log ?? claim(moved.first { $0.dose == time && !used.contains($0.log.id) }?.log)
        }
        return zip(times, withMoved).map { time, log in
            log ?? claim(looseLog(near: time, logs: logs.filter { !used.contains($0.id) }))
        }
    }

    private static func isSaved(_ log: DoseLog, for time: Date) -> Bool {
        guard let scheduled = log.scheduledFor else { return false }
        return abs(scheduled.timeIntervalSince(time)) < sameDoseTolerance
    }

    /// Logs saved for a time the schedule doesn't have here, each with the nearest dose it does have.
    private static func movedLogs(for medication: Medication, near times: [Date], logs: [DoseLog],
                                  calendar: Calendar) -> [(log: DoseLog, dose: Date)] {
        guard let first = times.first, let last = times.last else { return [] }
        let reach = first.addingTimeInterval(-movedDoseWindow)...last.addingTimeInterval(movedDoseWindow)
        return logs.compactMap { log in
            guard let saved = log.scheduledFor, reach.contains(saved),
                  let nearest = nearestDose(to: saved, of: medication, recordedAt: log.createdAt, calendar: calendar),
                  abs(nearest.timeIntervalSince(saved)) >= sameDoseTolerance else { return nil }
            return (log, nearest)
        }
    }

    /// The dose on the schedule that one recorded for `saved` counts for now, if any is close enough.
    private static func nearestDose(to saved: Date, of medication: Medication, recordedAt: Date, calendar: Calendar) -> Date? {
        func distance(_ time: Date) -> TimeInterval { abs(time.timeIntervalSince(saved)) }
        let window = recordedAt < medication.updatedAt ? editedDoseWindow : movedDoseWindow
        return [-1, 0, 1]
            .compactMap { calendar.date(byAdding: .day, value: $0, to: saved) }
            .flatMap { clockTimes(for: medication, on: $0, calendar: calendar) }
            .min { distance($0) < distance($1) }
            .flatMap { distance($0) < window ? $0 : nil }
    }

    /// The log without a scheduled time that was taken closest to `time`, within the window.
    private static func looseLog(near time: Date, logs: [DoseLog]) -> DoseLog? {
        logs.filter { $0.scheduledFor == nil }
            .compactMap { log -> (DoseLog, TimeInterval)? in
                let delay = (log.takenAt ?? log.createdAt).timeIntervalSince(time)
                return (-dueLead...looseMatchWindow).contains(delay) ? (log, abs(delay)) : nil
            }
            .min { $0.1 < $1.1 }?.0
    }
}

/// Adherence for one day: taken / scheduled (skipped counts as scheduled-not-taken).
public struct DayAdherence: Hashable, Sendable, Identifiable {
    public var day: Date
    public var scheduled: Int
    public var taken: Int
    public var skipped: Int
    public var id: Date { day }

    public init(day: Date, scheduled: Int, taken: Int, skipped: Int) {
        self.day = day
        self.scheduled = scheduled
        self.taken = taken
        self.skipped = skipped
    }

    /// 0…1, or nil when nothing was scheduled.
    public var ratio: Double? { scheduled == 0 ? nil : Double(taken) / Double(scheduled) }
}

public enum Adherence {
    /// The seven days ending with `end`'s day, oldest first. Future doses today are not counted.
    public static func week(ending end: Date, medications: [Medication], logs: [DoseLog], now: Date,
                            calendar: Calendar = .current) -> [DayAdherence] {
        (0..<7).reversed().compactMap { offset -> DayAdherence? in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: end)) else { return nil }
            return self.day(day, medications: medications, logs: logs, now: now, calendar: calendar)
        }
    }

    public static func day(_ day: Date, medications: [Medication], logs: [DoseLog], now: Date,
                           calendar: Calendar = .current) -> DayAdherence {
        let doses = DoseSchedule.doses(on: day, medications: medications, logs: logs, now: now, calendar: calendar)
            .filter { $0.scheduledFor <= now || $0.state == .taken || $0.state == .skipped }
        let taken = doses.filter { $0.state == .taken }.count
        let skipped = doses.filter { $0.state == .skipped }.count
        return DayAdherence(day: calendar.startOfDay(for: day), scheduled: doses.count, taken: taken, skipped: skipped)
    }

    /// Overall ratio across days that had doses, or nil.
    public static func overall(_ days: [DayAdherence]) -> Double? {
        let scheduled = days.reduce(0) { $0 + $1.scheduled }
        guard scheduled > 0 else { return nil }
        return Double(days.reduce(0) { $0 + $1.taken }) / Double(scheduled)
    }
}
