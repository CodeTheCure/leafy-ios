import Foundation
import LeafyCore

// Pure medication helpers: schedule wording, per-medication history and dose counts.

enum MedicationForms {
    static let common = ["tablet", "capsule", "liquid", "injection", "patch", "cream", "drops", "inhaler", "spray"]
}

enum MedicationWording {
    /// "8:00 AM" for "08:00" in the person's locale; the raw text when malformed.
    static func clockLabel(_ text: String, calendar: Calendar = .current) -> String {
        guard let clock = LeafyDates.clock(text),
              let date = calendar.date(bySettingHour: clock.hour, minute: clock.minute, second: 0,
                                       of: calendar.startOfDay(for: Date())) else { return text }
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// Valid "HH:mm" times, earliest first, without duplicates.
    static func sortedTimes(_ times: [String]) -> [String] {
        let valid = times.compactMap { text -> (Int, String)? in
            guard let clock = LeafyDates.clock(text) else { return nil }
            return (clock.hour * 60 + clock.minute, String(format: "%02d:%02d", clock.hour, clock.minute))
        }
        var seen = Set<String>()
        return valid.sorted { $0.0 < $1.0 }.compactMap { seen.insert($0.1).inserted ? $0.1 : nil }
    }

    /// "Every day at 8:00 AM and 8:00 PM", "Mon, Tue at 9:00 AM", "When needed".
    static func schedule(_ schedule: MedicationSchedule, calendar: Calendar = .current) -> String {
        let times = sortedTimes(schedule.times).map { clockLabel($0, calendar: calendar) }
        guard !times.isEmpty else { return "When needed" }
        return "\(schedule.days.summary) at \(times.formatted(.list(type: .and)))"
    }
}

/// Counts of past scheduled doses over a period. Doses still due or upcoming aren't counted.
struct MedicationDoseCounts: Hashable {
    var taken = 0
    var skipped = 0
    var notLogged = 0
    /// Taken doses logged without a schedule ("when needed" or extra).
    var extra = 0

    var counted: Int { taken + skipped + notLogged }
    /// Taken ÷ counted, or nil when nothing was scheduled.
    var ratio: Double? { counted == 0 ? nil : Double(taken) / Double(counted) }
    var percent: Int? { ratio.map { Int(($0 * 100).rounded()) } }
}

struct MedicationHistoryEntry: Hashable, Identifiable {
    /// Scheduled time, or when it was logged for extra doses.
    var time: Date
    var state: ScheduledDose.State
    var takenAt: Date?
    var logId: String?
    var isExtra: Bool

    var id: String { "\(Int(time.timeIntervalSince1970))|\(logId ?? "-")|\(isExtra)" }
}

struct MedicationHistoryDay: Hashable, Identifiable {
    var day: Date
    var entries: [MedicationHistoryEntry]
    var id: Date { day }
}

enum MedicationInsights {
    /// Each of the last `days` days (newest first) with scheduled doses and their states, plus logs
    /// that didn't match a scheduled time (shown as extra doses). Days with nothing are left out.
    static func history(for medication: Medication, logs: [DoseLog], days: Int = 14, now: Date,
                        calendar: Calendar = .current) -> [MedicationHistoryDay] {
        let medLogs = logs.filter { $0.medicationId == medication.id }
        let today = calendar.startOfDay(for: now)
        return (0..<max(days, 1)).compactMap { offset -> MedicationHistoryDay? in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let entries = self.entries(for: medication, logs: medLogs, day: day, now: now, calendar: calendar)
            return entries.isEmpty ? nil : MedicationHistoryDay(day: day, entries: entries)
        }
    }

    static func entries(for medication: Medication, logs: [DoseLog], day: Date, now: Date,
                        calendar: Calendar = .current) -> [MedicationHistoryEntry] {
        let scheduled = DoseSchedule.doses(on: day, medications: [medication], logs: logs, now: now, calendar: calendar)
            .filter { $0.scheduledFor <= now || $0.logId != nil }
        let used = Set(scheduled.compactMap(\.logId))
        let byId = Dictionary(logs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var entries = scheduled.map { dose in
            MedicationHistoryEntry(time: dose.scheduledFor, state: dose.state,
                                   takenAt: dose.logId.flatMap { byId[$0]?.takenAt }, logId: dose.logId, isExtra: false)
        }
        let extras = logs.filter { log in
            !used.contains(log.id) && calendar.isDate(log.takenAt ?? log.scheduledFor ?? log.createdAt, inSameDayAs: day)
        }
        entries += extras.map { log in
            MedicationHistoryEntry(time: log.takenAt ?? log.scheduledFor ?? log.createdAt,
                                   state: log.status == .skipped ? .skipped : .taken,
                                   takenAt: log.takenAt, logId: log.id, isExtra: true)
        }
        return entries.sorted { $0.time > $1.time }
    }

    /// Dose counts for one medication from the start of `range` through `now`.
    static func counts(for medication: Medication, logs: [DoseLog], range: ClosedRange<Date>, now: Date,
                       calendar: Calendar = .current) -> MedicationDoseCounts {
        let medLogs = logs.filter { $0.medicationId == medication.id }
        var counts = MedicationDoseCounts()
        var day = calendar.startOfDay(for: range.lowerBound)
        let last = calendar.startOfDay(for: min(range.upperBound, now))
        while day <= last {
            for entry in entries(for: medication, logs: medLogs, day: day, now: now, calendar: calendar) {
                if entry.isExtra {
                    if entry.state == .taken { counts.extra += 1 }
                    continue
                }
                switch entry.state {
                case .taken: counts.taken += 1
                case .skipped: counts.skipped += 1
                case .notLogged: counts.notLogged += 1
                case .due, .upcoming: break
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return counts
    }

    /// The `updatedAt` to save with an edit. Editing a medicine that was already stopped keeps the old
    /// one, because it marks where its history ends.
    static func editStamp(previous: Medication?, isActive: Bool, now: Date) -> Date {
        guard let previous, !previous.active, !isActive else { return now }
        return previous.updatedAt
    }

    /// Spoken/visible words for one adherence day, e.g. "Tuesday: 2 of 3 taken".
    static func adherenceLabel(_ day: DayAdherence, calendar: Calendar = .current) -> String {
        let name = day.day.formatted(.dateTime.weekday(.wide))
        guard day.scheduled > 0 else { return "\(name): no doses scheduled" }
        var text = "\(name): \(day.taken) of \(day.scheduled) taken"
        if day.skipped > 0 { text += ", \(day.skipped) skipped" }
        return text
    }
}
