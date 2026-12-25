import Foundation
import LeafyAssistantKit
import LeafyCore

// Health journal tools: symptoms, doses, medications, appointments, what's next, the week.
extension AssistantToolExecutor {
    // MARK: - Symptoms

    /// Severity used when the person gave no hint ("log a headache").
    static let defaultSeverity = 5

    func logSymptom(_ input: JSONValue) -> AssistantToolOutcome {
        let name = text(input["symptom"], limit: 60).assistantCapitalized
        guard !name.isEmpty else { return failure("log_symptom", "Missing symptom.", reply: "Which symptom should I log?") }
        let given = input["severity"]?.intValue
        let reference = now()
        if let previous = symptomToAmend(name, input: input) {
            return amend(previous, name: name, severity: given, notes: text(input["notes"], limit: 2_000))
        }
        let severity = Severity.clamp(given ?? Self.defaultSeverity)
        let occurredAt = date(input["occurredAt"]).map { $0 > reference.addingTimeInterval(300) ? reference : $0 } ?? reference
        let source: SymptomSource = origin == .agent ? .agent : (spokenOrigin ? .voice : .manual)
        let log = SymptomLog(symptom: name, severity: severity, notes: text(input["notes"], limit: 2_000),
                             occurredAt: occurredAt, source: source, createdAt: reference)
        guard store.save(log) else {
            return failure("log_symptom", "Saving failed.", reply: "I couldn't save that. Please try again.")
        }
        loggedSymptom = log
        return success("log_symptom", title: "Logged \(name.assistantLowerFirst), \(severity)/10",
                       content: ["logged": ["symptom": .string(name), "severity": .number(Double(severity)),
                                            "occurredAt": .string(LeafyDates.iso(occurredAt)), "severityGuessed": .bool(given == nil)]],
                       reply: Self.symptomReply(name, severity: severity, guessed: given == nil))
    }

    /// An urgent symptom is never called "moderate" on Leafy's own say-so.
    static func symptomReply(_ name: String, severity: Int, guessed: Bool) -> String {
        let lower = name.assistantLowerFirst
        guard guessed else { return "Logged your \(lower), \(severity) out of 10." }
        if EmergencyAdvice.check(name, regionCode: nil) != nil {
            return "Logged your \(lower). You can set how strong it is in your journal."
        }
        return "Logged your \(lower). I set it to moderate, \(severity) out of 10. You can change it in your journal."
    }

    /// The symptom logged earlier in this conversation, when this call is about changing it.
    private func symptomToAmend(_ name: String, input: JSONValue) -> SymptomLog? {
        guard let id = amendableSymptomId, let previous = store.symptomLogs.first(where: { $0.id == id }) else { return nil }
        if input["amend"]?.boolValue == true { return previous }
        let isSame = previous.symptom.caseInsensitiveCompare(name) == .orderedSame
        return origin == .agent && isSame ? previous : nil
    }

    private func amend(_ previous: SymptomLog, name: String, severity: Int?, notes: String) -> AssistantToolOutcome {
        var updated = previous
        updated.symptom = name
        updated.severity = severity.map(Severity.clamp) ?? previous.severity
        updated.notes = notes.isEmpty ? previous.notes : notes
        guard store.save(updated) else {
            return failure("log_symptom", "Saving failed.", reply: "I couldn't save that. Please try again.")
        }
        loggedSymptom = updated
        let lower = name.assistantLowerFirst
        return success("log_symptom", title: "Changed \(lower) to \(updated.severity)/10",
                       content: ["changed": ["symptom": .string(name), "severity": .number(Double(updated.severity))]],
                       reply: "Changed your \(lower) to \(updated.severity) out of 10.")
    }

    // MARK: - Medications

    func addMedication(_ input: JSONValue) -> AssistantToolOutcome {
        let name = text(input["name"], limit: 80).assistantCapitalized
        guard !name.isEmpty else { return failure("add_medication", "Missing name.", reply: "What's the medication called?") }
        if store.activeMedications.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return failure("add_medication", "\(name) is already in the list.", reply: "\(name) is already in your medications.")
        }
        let times = (input["times"]?.arrayValue ?? []).compactMap { Self.clockText($0.stringValue ?? "") }
        guard !times.isEmpty else {
            return failure("add_medication", "times must be HH:mm values.", reply: "What time of day do you take \(name)?")
        }
        let weekdays = (input["weekdays"]?.arrayValue ?? []).compactMap(\.intValue).filter { (0...6).contains($0) }
        let days: ScheduleDays = weekdays.isEmpty ? .daily : .weekdays(Array(Set(weekdays)).sorted())
        let startedOn = input["startedOn"]?.stringValue.flatMap { LeafyDates.date(fromDay: $0, calendar: calendar) != nil ? $0 : nil }
        let form = text(input["form"], limit: 40)
        let medication = Medication(name: name, dose: text(input["dose"], limit: 40), form: form.isEmpty ? nil : form,
                                    schedule: MedicationSchedule(times: Array(Set(times)).sorted(), days: days),
                                    instructions: text(input["instructions"], limit: 500), startedOn: startedOn, createdAt: now())
        store.save(medication)
        let spokenTimes = medication.schedule.times.compactMap { clock -> String? in
            guard let parts = LeafyDates.clock(clock),
                  let date = calendar.date(bySettingHour: parts.hour, minute: parts.minute, second: 0, of: now()) else { return nil }
            return AssistantSpoken.time(date, calendar: calendar)
        }
        let schedule = days == .daily ? "every day" : days.summary.lowercased()
        let reply = "Added \(medication.displayName), \(schedule) at \(AssistantSpoken.list(spokenTimes))."
        return success("add_medication", title: "Added \(medication.displayName)",
                       content: ["medication": ["id": .string(medication.id), "name": .string(name),
                                                "times": .array(medication.schedule.times.map { .string($0) })]],
                       reply: reply)
    }

    /// "08:00", "8:30 pm", "20:15" → "HH:mm".
    static func clockText(_ raw: String) -> String? {
        if let parts = LeafyDates.clock(raw.trimmingCharacters(in: .whitespaces)) {
            return String(format: "%02d:%02d", parts.hour, parts.minute)
        }
        return TimeGrammar.parseClock(raw).map { TimeGrammar.clockString($0) }
    }

    // MARK: - Appointments

    func addAppointment(_ input: JSONValue) -> AssistantToolOutcome {
        let title = text(input["title"], limit: 120).assistantCapitalized
        guard let startsAt = date(input["startsAt"]) else {
            return failure("add_appointment", "startsAt must be an ISO-8601 date-time.", reply: "When is the appointment?")
        }
        let reference = now()
        if startsAt < reference.addingTimeInterval(-86_400) {
            return failure("add_appointment", "That time is in the past.", reply: "That time has already passed. When is the appointment?")
        }
        let endsAt = date(input["endsAt"]).flatMap { $0 > startsAt ? $0 : nil }
        let appointment = Appointment(title: title.isEmpty ? "Appointment" : title, provider: text(input["provider"], limit: 120),
                                      location: text(input["location"], limit: 200), startsAt: startsAt, endsAt: endsAt,
                                      notes: text(input["notes"], limit: 2_000), createdAt: reference)
        store.save(appointment)
        let reply = "Added \(Self.phrase(for: appointment)) \(AssistantSpoken.when(startsAt, now: reference, calendar: calendar))."
        return success("add_appointment", title: "Added \(appointment.title)",
                       content: ["appointment": ["id": .string(appointment.id), "title": .string(appointment.title),
                                                 "startsAt": .string(LeafyDates.iso(startsAt))]],
                       reply: reply)
    }

    func addQuestion(_ input: JSONValue) -> AssistantToolOutcome {
        let question = text(input["question"], limit: 300).assistantCapitalized
        guard !question.isEmpty else { return failure("add_question_for_appointment", "Missing question.", reply: "What would you like to ask?") }
        let upcoming = store.upcomingAppointments.sorted { $0.startsAt < $1.startsAt }
        guard let next = upcoming.first else {
            return failure("add_question_for_appointment", "There is no upcoming appointment.",
                           reply: "You don't have an upcoming appointment yet. Add one in the Journal, then I can keep questions for it.")
        }
        let hint = text(input["appointment"], limit: 120).lowercased()
        let matched = hint.isEmpty ? nil : upcoming.first { appointment in
            let haystack = "\(appointment.title) \(appointment.provider) \(appointment.location)".lowercased()
            return haystack.contains(hint) || hint.split(separator: " ").contains { $0.count > 2 && haystack.contains($0) }
        }
        var appointment = matched ?? next
        let reference = now()
        let when = AssistantSpoken.day(appointment.startsAt, now: reference, calendar: calendar)
        if appointment.questions.contains(where: { $0.caseInsensitiveCompare(question) == .orderedSame }) {
            return success("add_question_for_appointment", title: "Question already saved",
                           content: ["appointment": .string(appointment.title), "alreadySaved": true],
                           reply: "That question is already on your list for \(Self.phrase(for: appointment)) \(when).")
        }
        appointment.questions.append(question)
        appointment.updatedAt = reference
        store.save(appointment)
        return success("add_question_for_appointment", title: "Added a question for \(appointment.title)",
                       content: ["appointment": .string(appointment.title), "startsAt": .string(LeafyDates.iso(appointment.startsAt)),
                                 "questions": .number(Double(appointment.questions.count))],
                       reply: "Added to your questions for \(Self.phrase(for: appointment)) \(when).")
    }

    /// "your appointment with Dr. Rao", "your chemo appointment", "Oncology check-up with Dr. Rao".
    static func phrase(for appointment: Appointment) -> String {
        let title = appointment.title.trimmingCharacters(in: .whitespaces)
        let lower = title.lowercased()
        let provider = appointment.provider.trimmingCharacters(in: .whitespaces)
        let base = lower.contains("appointment") || lower.contains("visit") ? "your \(title.assistantLowerFirst)" : title
        if provider.isEmpty || lower.contains(provider.lowercased()) { return base }
        return "\(base) with \(provider)"
    }

    // MARK: - What's next

    func whatsNext(_ input: JSONValue) -> AssistantToolOutcome {
        let about = input["about"]?.stringValue ?? "all"
        let reference = now()
        var sentences: [String] = []
        var content: [String: JSONValue] = [:]

        if about == "all" || about == "doses" {
            let upcoming = DoseSchedule.upcoming(from: reference, medications: store.medications, logs: store.doseLogs, calendar: calendar)
            content["doses"] = .array(upcoming.prefix(6).map { dose in
                ["medication": .string(dose.medicationName), "dose": .string(dose.dose),
                 "scheduledFor": .string(LeafyDates.iso(dose.scheduledFor)), "state": .string(dose.state.rawValue)]
            })
            if let next = upcoming.first {
                let together = upcoming.filter { abs($0.scheduledFor.timeIntervalSince(next.scheduledFor)) < 60 }
                let names = AssistantSpoken.list(together.map { "\($0.medicationName) \($0.dose)".trimmingCharacters(in: .whitespaces) })
                let time = AssistantSpoken.time(next.scheduledFor, calendar: calendar)
                sentences.append(next.state == .due
                    ? "\(names) \(together.count == 1 ? "is" : "are") due now, at \(time)."
                    : "Your next dose is \(names) \(AssistantSpoken.when(next.scheduledFor, now: reference, calendar: calendar)).")
            } else if about == "doses" {
                sentences.append(store.activeMedications.isEmpty
                    ? "You don't have any medications set up yet."
                    : "No more doses are scheduled in the next day.")
            }
        }

        if about == "all" || about == "reminders" {
            let pending = store.pendingReminders
                .map { ($0, $0.nextDue(after: reference, calendar: calendar)) }
                .filter { $0.1 >= reference.addingTimeInterval(-60) }
                .sorted { $0.1 < $1.1 }
            content["reminders"] = .array(pending.prefix(5).map { reminder, due in
                ["text": .string(reminder.text), "dueAt": .string(LeafyDates.iso(due)), "kind": .string(reminder.kind.rawValue)]
            })
            if let first = pending.first {
                let (reminder, due) = first
                if reminder.kind == .timer {
                    let name = reminder.text.caseInsensitiveCompare("Timer") == .orderedSame ? "timer" : "\(reminder.text.assistantLowerFirst) timer"
                    sentences.append("Your \(name) ends at \(AssistantSpoken.time(due, calendar: calendar)).")
                } else {
                    sentences.append("Reminder \(AssistantSpoken.when(due, now: reference, calendar: calendar)): \(reminder.text.assistantLowerFirst).")
                }
            } else if about == "reminders" {
                sentences.append("You don't have any reminders coming up.")
            }
        }

        if about == "all" || about == "appointments" {
            let upcoming = store.upcomingAppointments.sorted { $0.startsAt < $1.startsAt }
            content["appointments"] = .array(upcoming.prefix(3).map { appointment in
                ["title": .string(appointment.title), "provider": .string(appointment.provider),
                 "startsAt": .string(LeafyDates.iso(appointment.startsAt)), "questions": .number(Double(appointment.questions.count))]
            })
            let horizon = reference.addingTimeInterval(about == "all" ? 7 * 86_400 : 365 * 86_400)
            if let next = upcoming.first, next.startsAt <= horizon {
                var sentence = "Next up: \(Self.phrase(for: next)) \(AssistantSpoken.when(next.startsAt, now: reference, calendar: calendar))."
                if !next.questions.isEmpty { sentence += " You have \(AssistantSpoken.plural(next.questions.count, "question")) ready." }
                sentences.append(sentence)
            } else if about == "appointments" {
                sentences.append("You don't have any appointments coming up.")
            }
        }

        let reply = sentences.isEmpty ? "Nothing is scheduled right now. You're all clear." : sentences.prefix(3).joined(separator: " ")
        return success("whats_next", title: "Checked what's next", content: .object(content), reply: reply, tainted: true)
    }

    // MARK: - The week

    func summarizeWeek(_ input: JSONValue) -> AssistantToolOutcome {
        let days = min(max(input["days"]?.intValue ?? 7, 1), 31)
        let reference = now()
        let since = reference.addingTimeInterval(-Double(days) * 86_400)
        let symptoms = store.symptomLogs.filter { $0.occurredAt >= since && $0.occurredAt <= reference }
        let groups = Dictionary(grouping: symptoms) { $0.symptom.lowercased() }
            .map { _, logs -> (name: String, count: Int, average: Double, worst: Int) in
                let average = Double(logs.map(\.severity).reduce(0, +)) / Double(logs.count)
                return (logs[0].symptom, logs.count, average, logs.map(\.severity).max() ?? 0)
            }
            .sorted { ($0.count, $0.average) > ($1.count, $1.average) }
        let adherence = (0..<days).compactMap { offset -> DayAdherence? in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: reference) else { return nil }
            return Adherence.day(day, medications: store.medications, logs: store.doseLogs, now: reference, calendar: calendar)
        }
        let scheduled = adherence.reduce(0) { $0 + $1.scheduled }
        let taken = adherence.reduce(0) { $0 + $1.taken }
        let skipped = adherence.reduce(0) { $0 + $1.skipped }
        let notes = store.notes.filter { $0.createdAt >= since }.count
        let nextAppointment = store.upcomingAppointments.sorted { $0.startsAt < $1.startsAt }
            .first { $0.startsAt <= reference.addingTimeInterval(7 * 86_400) }

        var sentences: [String] = []
        let span = days == 7 ? "this past week" : "the last \(days) days"
        if groups.isEmpty {
            sentences.append("You didn't log any symptoms \(span).")
        } else {
            let top = groups.prefix(2).map { group -> String in
                let times = group.count == 1 ? "once" : (group.count == 2 ? "twice" : "\(group.count) times")
                return "\(group.name.assistantLowerFirst) \(times), averaging \(Int(group.average.rounded())) out of 10"
            }
            sentences.append("\(span.assistantCapitalized) you logged \(AssistantSpoken.plural(symptoms.count, "symptom")): \(AssistantSpoken.list(top)).")
        }
        if scheduled > 0 { sentences.append("You took \(taken) of \(scheduled) scheduled doses.") }
        if let nextAppointment {
            sentences.append("Next up is \(Self.phrase(for: nextAppointment)) \(AssistantSpoken.when(nextAppointment.startsAt, now: reference, calendar: calendar)).")
        }
        let content: JSONValue = [
            "days": .number(Double(days)),
            "symptoms": .array(groups.map { ["symptom": .string($0.name), "count": .number(Double($0.count)),
                                              "averageSeverity": .number(($0.average * 10).rounded() / 10), "worst": .number(Double($0.worst))] }),
            "doses": ["scheduled": .number(Double(scheduled)), "taken": .number(Double(taken)), "skipped": .number(Double(skipped))],
            "notesWritten": .number(Double(notes)),
            "nextAppointment": nextAppointment.map { .string("\($0.title) at \(LeafyDates.iso($0.startsAt))") } ?? .null,
            "note": "Facts only. Do not interpret medically.",
        ]
        return success("summarize_week", title: "Summarised \(span)", content: content, reply: sentences.joined(separator: " "),
                       tainted: true)
    }
}
