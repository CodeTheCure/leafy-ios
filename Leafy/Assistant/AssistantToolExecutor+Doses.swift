import Foundation
import LeafyAssistantKit
import LeafyCore

extension AssistantToolExecutor {
    func logDose(_ input: JSONValue) -> AssistantToolOutcome {
        let active = store.activeMedications
        guard !active.isEmpty else {
            return failure("log_dose", "The person has no active medications.",
                           reply: "You don't have any medications set up yet. You can add them in the Journal.")
        }
        let status: DoseStatus = input["status"]?.stringValue == "skipped" ? .skipped : .taken
        let reference = now()
        let takenAt = date(input["takenAt"]).map { min($0, reference) } ?? reference
        var targets: [Medication] = []
        if let id = input["medicationId"]?.stringValue, let medication = active.first(where: { $0.id == id }) {
            targets = [medication]
        } else if let spoken = input["medication"]?.stringValue?.trimmingCharacters(in: .whitespaces), !spoken.isEmpty {
            let options = active.map { RouterMedication(id: $0.id, name: $0.name) }
            guard let match = RouterMedicationMatcher.match(spoken, in: options),
                  let medication = active.first(where: { $0.id == match.id }) else {
                return failure("log_dose", "No active medication matches \"\(spoken)\". Active: \(active.map(\.name).joined(separator: ", ")).",
                               reply: "I couldn't find \(spoken) in your medications. You can add it in the Journal.")
            }
            targets = [medication]
        }
        let picker = AssistantDosePicker(medications: store.medications, logs: store.doseLogs, now: reference,
                                         calendar: calendar, status: status)
        let pick = picker.pick(targets: targets, anchor: date(input["scheduledFor"]), period: input["period"]?.stringValue)
        guard pick != AssistantDosePick() else {
            return failure("log_dose", "No dose is scheduled around that time.",
                           reply: "I couldn't find a dose due around now. You can log it from Today or the Journal.")
        }
        for dose in pick.toLog {
            guard store.logDose(medicationId: dose.medicationId, scheduledFor: dose.scheduledFor, status: status,
                                at: takenAt) != nil else { return saveFailed("log_dose") }
        }
        for medication in pick.unscheduled {
            guard store.logDose(medicationId: medication.id, scheduledFor: nil, status: status, at: takenAt) != nil
            else { return saveFailed("log_dose") }
        }
        return doseOutcome(pick, status: status, picker: picker)
    }

    private func saveFailed(_ tool: String) -> AssistantToolOutcome {
        failure(tool, "Saving failed.", reply: "I couldn't save that. Please try again.")
    }

    private func doseOutcome(_ pick: AssistantDosePick, status: DoseStatus,
                             picker: AssistantDosePicker) -> AssistantToolOutcome {
        func time(_ date: Date) -> String { AssistantSpoken.time(date, calendar: calendar) }
        let loggedNames = pick.toLog.map { "your \(time($0.scheduledFor)) \($0.medicationName)" }
            + pick.unscheduled.map { "your \($0.name)" }
        var sentences: [String] = []
        if !loggedNames.isEmpty {
            sentences.append(status == .skipped
                ? "Marked \(AssistantSpoken.list(loggedNames)) as skipped."
                : "Logged \(AssistantSpoken.list(loggedNames)).")
        }
        sentences += pick.already.map { dose in
            let verb = dose.state == .skipped ? "marked skipped" : "logged"
            return "Your \(time(dose.scheduledFor)) \(dose.medicationName) was already \(verb) at \(time(picker.loggedAt(dose)))."
        }
        sentences += pick.notDue.map { dose in
            "Your next dose of \(dose.medicationName) is \(AssistantSpoken.when(dose.scheduledFor, now: now(), calendar: calendar)). It isn't due yet, so I didn't log it."
        }
        let doses: [JSONValue] = pick.toLog.map { ["medication": .string($0.medicationName), "scheduledFor": .string(LeafyDates.iso($0.scheduledFor))] }
            + pick.unscheduled.map { ["medication": .string($0.name), "scheduledFor": .null] }
        let content: JSONValue = [
            "status": .string(status.rawValue), "logged": .array(doses),
            "alreadyLogged": .array(pick.already.map { .string($0.medicationName) }),
            "notDueYet": .array(pick.notDue.map { .string($0.medicationName) }),
        ]
        let short = loggedNames.map { $0.replacingOccurrences(of: "your ", with: "") }
        let title = loggedNames.isEmpty
            ? (pick.already.isEmpty ? "No dose due yet" : "Dose already logged")
            : (status == .skipped ? "Skipped " : "Logged ") + AssistantSpoken.list(short)
        return success("log_dose", title: title, content: content, reply: sentences.joined(separator: " "))
    }

    nonisolated static func hours(for period: String) -> Set<Int> {
        switch period {
        case "morning": return Set(4..<12)
        case "afternoon": return Set(12..<17)
        case "evening": return Set(17..<21)
        default: return Set(21..<24).union(0..<4)
        }
    }
}
