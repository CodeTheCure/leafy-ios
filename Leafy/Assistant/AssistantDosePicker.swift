import Foundation
import LeafyCore

/// Which scheduled doses "I took it" means. Two rules come first: never mark a dose that is not due
/// yet, and never invite a second one (say it is already logged instead).
struct AssistantDosePick: Equatable {
    var toLog: [ScheduledDose] = []
    var already: [ScheduledDose] = []
    /// Named medications with no scheduled dose around now: logged as taken outside the schedule.
    var unscheduled: [Medication] = []
    /// Doses that are coming soon but are not due yet.
    var notDue: [ScheduledDose] = []
}

struct AssistantDosePicker {
    var medications: [Medication]
    var logs: [DoseLog]
    var now: Date
    var calendar: Calendar
    var status: DoseStatus = .taken

    /// A dose can be marked this far ahead. Skipping ahead is harmless, so it gets longer.
    private var lead: TimeInterval { status == .skipped ? 6 * 3_600 : DoseSchedule.dueLead }

    func pick(targets: [Medication], anchor: Date?, period: String?) -> AssistantDosePick {
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now.addingTimeInterval(-86_400)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
        let all = [yesterday, now, tomorrow].flatMap {
            DoseSchedule.doses(on: $0, medications: medications.filter(\.active), logs: logs, now: now, calendar: calendar)
        }
        let ids = Set(targets.map(\.id))
        let mine = all.filter { ids.isEmpty || ids.contains($0.medicationId) }
        let pool = mine.filter { matches($0, ids: ids, anchor: anchor, period: period) }

        if targets.isEmpty {
            var result = choose(pool, asGroup: true)
            if result == AssistantDosePick() { result.notDue = Array(upcomingBeyondLead(mine).prefix(1)) }
            return result
        }
        var result = AssistantDosePick()
        for medication in targets {
            let own = pool.filter { $0.medicationId == medication.id }
            var picked = choose(own, asGroup: false)
            if picked == AssistantDosePick() {
                picked = outsideSchedule(medication, mine: mine, isSpecific: anchor != nil || period != nil)
            }
            result.toLog += picked.toLog
            result.already += picked.already
            result.unscheduled += picked.unscheduled
            result.notDue += picked.notDue
        }
        return result
    }

    private func matches(_ dose: ScheduledDose, ids: Set<String>, anchor: Date?, period: String?) -> Bool {
        let distance = abs(dose.scheduledFor.timeIntervalSince(anchor ?? now))
        guard dose.scheduledFor <= now.addingTimeInterval(lead) else { return false }
        if anchor != nil { return distance <= 90 * 60 }
        if let period {
            return calendar.isDate(dose.scheduledFor, inSameDayAs: now)
                && AssistantToolExecutor.hours(for: period).contains(calendar.component(.hour, from: dose.scheduledFor))
        }
        return distance <= (ids.isEmpty ? 4 : 6) * 3_600
    }

    /// Past-due open doses first; then what was just logged; then one due very soon. Saying it twice
    /// means the dose just logged, not one missed hours ago.
    private func choose(_ pool: [ScheduledDose], asGroup: Bool) -> AssistantDosePick {
        let open = pool.filter(\.isOpen)
        let logged = pool.filter { !$0.isOpen }
        let justLogged = logged.filter { now.timeIntervalSince(loggedAt($0)) <= DoseSchedule.dueLead }
        let pastDue = open.filter { $0.scheduledFor <= now }
        let isRepeat = !justLogged.isEmpty && pastDue.allSatisfy { $0.state == .notLogged }
        if !pastDue.isEmpty, !isRepeat { return AssistantDosePick(toLog: nearest(pastDue, asGroup: asGroup)) }
        if !justLogged.isEmpty { return AssistantDosePick(already: nearest(justLogged, asGroup: asGroup)) }
        if !open.isEmpty { return AssistantDosePick(toLog: nearest(open, asGroup: asGroup)) }
        return AssistantDosePick(already: nearest(logged, asGroup: asGroup))
    }

    private func outsideSchedule(_ medication: Medication, mine: [ScheduledDose], isSpecific: Bool) -> AssistantDosePick {
        // Close to the next dose, "I took it" may well mean that one early: say when it is due instead.
        let soon = upcomingBeyondLead(mine.filter { $0.medicationId == medication.id })
            .filter { $0.scheduledFor.timeIntervalSince(now) <= DoseSchedule.looseMatchWindow }
        if let first = soon.first { return AssistantDosePick(notDue: [first]) }
        let recent = logs.filter { $0.medicationId == medication.id && $0.scheduledFor == nil }
            .first { abs(now.timeIntervalSince($0.takenAt ?? $0.createdAt)) <= DoseSchedule.dueLead }
        if !isSpecific, let recent {
            let dose = ScheduledDose(medicationId: medication.id, medicationName: medication.name, dose: medication.dose,
                                     scheduledFor: recent.takenAt ?? recent.createdAt,
                                     state: recent.status == .skipped ? .skipped : .taken, logId: recent.id)
            return AssistantDosePick(already: [dose])
        }
        return AssistantDosePick(unscheduled: [medication])
    }

    private func upcomingBeyondLead(_ doses: [ScheduledDose]) -> [ScheduledDose] {
        doses.filter { $0.isOpen && $0.scheduledFor > now.addingTimeInterval(lead) }
            .sorted { $0.scheduledFor < $1.scheduledFor }
    }

    /// The closest dose, or every dose sharing the closest time ("I took my pills").
    private func nearest(_ doses: [ScheduledDose], asGroup: Bool) -> [ScheduledDose] {
        func distance(_ dose: ScheduledDose) -> TimeInterval { abs(dose.scheduledFor.timeIntervalSince(now)) }
        guard let first = doses.min(by: { distance($0) < distance($1) }) else { return [] }
        guard asGroup else { return [first] }
        return doses.filter { abs($0.scheduledFor.timeIntervalSince(first.scheduledFor)) < 60 }
            .sorted { $0.medicationName < $1.medicationName }
    }

    func loggedAt(_ dose: ScheduledDose) -> Date {
        guard let log = logs.first(where: { $0.id == dose.logId }) else { return dose.scheduledFor }
        return log.takenAt ?? log.createdAt
    }
}
