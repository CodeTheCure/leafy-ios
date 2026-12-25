import Foundation
import LeafyAssistantKit
import LeafyCore
import UIKit

/// A yes/no question Leafy puts to the person before an outward action (call, text, link, share)
/// or a write that follows untrusted content. Shows the exact name, number and message.
struct AssistantConfirmationRequest: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var summary: String
    /// Extra exact text, e.g. the message body or full link.
    var detail: String?
    var confirmTitle: String = "Do it"
    var systemImage: String = "questionmark.circle"
}

/// Who asked for a tool: the local router (the person's own words) or a model.
enum AssistantToolOrigin: Equatable {
    case router(spoken: Bool)
    case agent
}

/// A search hit shown under Leafy's reply.
struct AssistantResultItem: Identifiable, Hashable {
    var id: String
    var kind: String
    var title: String
    var snippet: String
    var systemImage: String
}

/// Runs assistant tools against `LeafyStore`: validation, the confirm/taint policy, then the action.
/// Every result has plain words for the person (`reply`) and data for the model (`content`).
@MainActor
final class AssistantToolExecutor: AssistantToolRunner {
    let store: LeafyStore
    let origin: AssistantToolOrigin
    let clock: AssistantWorkClock
    var calendar: Calendar = .current
    var now: () -> Date = Date.init

    // Injected so tests (and the session) can stand in for UIKit, Contacts and ActivityKit.
    var confirm: (AssistantConfirmationRequest) async -> Bool = { _ in false }
    var onProgress: (String, LeafyMood) -> Void = { _, _ in }
    var onShare: (URL) -> Void = { _ in }
    var openURL: (URL) async -> Bool = { url in await UIApplication.shared.open(url) }
    var canOpenURL: (URL) -> Bool = { UIApplication.shared.canOpenURL($0) }
    var findContact: (String) async -> Result<AssistantContactLookup.Match, AssistantContactLookup.Failure> = { await AssistantContactLookup.find($0) }
    var startTimerActivity: (String, String, Date) -> Void = { id, label, endsAt in
        LiveActivityController.shared.startTimer(id: id, label: label, endsAt: endsAt)
    }

    /// Asks for notification permission the first time it's needed; false when alerts are off.
    var ensureNotifications: () async -> Bool = { await NotificationScheduler.shared.ensureAuthorization() }
    /// A symptom log from earlier in the conversation that "make it a 7" may change.
    var amendableSymptomId: String?
    /// The symptom logged or changed by this request.
    var loggedSymptom: SymptomLog?

    /// Search hits from this request, for the sheet.
    private(set) var results: [AssistantResultItem] = []
    /// Everything this executor did, in order.
    private(set) var actions: [AssistantActionRecord] = []

    init(store: LeafyStore, origin: AssistantToolOrigin, clock: AssistantWorkClock = AssistantWorkClock()) {
        self.store = store
        self.origin = origin
        self.clock = clock
    }

    // MARK: - Running

    func run(_ call: AssistantToolCall, tainted: Bool) async -> AssistantToolOutcome {
        guard let spec = AssistantToolCatalog.spec(named: call.name) else {
            return failure(call.name, "Unknown tool \(call.name).", reply: "I can't do that one yet.")
        }
        if let problem = AssistantToolValidation.problem(with: call.input, schema: spec.inputSchema) {
            return failure(call.name, problem, reply: "I didn't quite catch the details. Could you say that another way?")
        }
        onProgress(spec.progressText, Self.mood(for: call.name))
        // After reading untrusted content, writes ask first (outward tools always ask, inside).
        if spec.risk != .confirm, AssistantToolPolicy.decide(spec, tainted: tainted) == .ask {
            let request = AssistantConfirmationRequest(
                title: "Go ahead?",
                summary: "Leafy wants to \(Self.verbPhrase(call.name)) after reading your saved notes.",
                detail: Self.inputSummary(call.input), confirmTitle: "Go ahead", systemImage: "hand.raised")
            guard await ask(request) else { return declined(call.name, title: Self.verbPhrase(call.name).assistantCapitalized) }
        }
        var outcome = await perform(call)
        if Self.alertTools.contains(call.name), !outcome.isError, !outcome.declined {
            outcome = await checkingAlerts(outcome, tool: call.name)
        }
        if let action = outcome.action { actions.append(action) }
        return outcome
    }

    /// Tools whose promise depends on a notification reaching the person.
    static let alertTools: Set<String> = ["create_reminder", "set_timer", "add_medication"]

    private func checkingAlerts(_ outcome: AssistantToolOutcome, tool: String) async -> AssistantToolOutcome {
        clock.pause()
        defer { clock.resume() }
        guard await !ensureNotifications() else { return outcome }
        let notice = "Notifications are off for Leafy, so I can't alert you. You can turn them on in the Settings app under Leafy."
        var result = outcome
        result.reply += " " + notice
        var content = (try? JSONValue.parse(outcome.content))?.objectValue ?? [:]
        content["warning"] = .string(notice)
        result.content = JSONValue.object(content).jsonString()
        return result
    }

    private func perform(_ call: AssistantToolCall) async -> AssistantToolOutcome {
        let input = call.input
        switch call.name {
        case "log_symptom": return logSymptom(input)
        case "log_dose": return logDose(input)
        case "add_medication": return addMedication(input)
        case "add_appointment": return addAppointment(input)
        case "add_question_for_appointment": return addQuestion(input)
        case "create_reminder": return createReminder(input)
        case "set_timer": return setTimer(input)
        case "create_note": return createNote(input)
        case "search_notes": return searchNotes(input)
        case "remember_fact": return await rememberFact(input)
        case "whats_next": return whatsNext(input)
        case "summarize_week": return summarizeWeek(input)
        case "call_contact": return await callContact(input)
        case "text_contact": return await textContact(input)
        case "open_app": return await openApp(input)
        case "open_url": return await openLink(input)
        case "share_visit_summary": return await shareVisitSummary()
        default: return failure(call.name, "Unknown tool \(call.name).", reply: "I can't do that one yet.")
        }
    }

    /// Puts a question to the person; working time is paused while they decide.
    func ask(_ request: AssistantConfirmationRequest) async -> Bool {
        clock.pause()
        defer { clock.resume() }
        return await confirm(request)
    }

    func addResults(_ items: [AssistantResultItem]) {
        results.append(contentsOf: items)
    }

    // MARK: - Outcomes

    func success(_ tool: String, title: String, content: JSONValue, reply: String, tainted: Bool = false) -> AssistantToolOutcome {
        if let error = store.lastError {
            return failure(tool, "Saving failed: \(error)", reply: "I couldn't save that. Please try again.")
        }
        var payload = content.objectValue ?? ["result": content]
        payload["ok"] = true
        return AssistantToolOutcome(content: JSONValue.object(payload).jsonString(), reply: reply,
                                    action: AssistantActionRecord(tool: tool, title: title, ok: true), tainted: tainted)
    }

    func failure(_ tool: String, _ detail: String, reply: String) -> AssistantToolOutcome {
        let content: JSONValue = ["ok": false, "error": .string(detail)]
        return AssistantToolOutcome(content: content.jsonString(), isError: true, reply: reply,
                                    action: AssistantActionRecord(tool: tool, title: reply, ok: false))
    }

    func declined(_ tool: String, title: String) -> AssistantToolOutcome {
        let content: JSONValue = ["ok": false, "declined": true,
                                  "message": "The person said no. Accept it; don't try again or ask again."]
        return AssistantToolOutcome(content: content.jsonString(), reply: "Okay, I won't.",
                                    action: AssistantActionRecord(tool: tool, title: "\(title) (declined)", ok: false), declined: true)
    }

    // MARK: - Helpers

    var spokenOrigin: Bool {
        if case .router(let spoken) = origin { return spoken }
        return false
    }

    func date(_ value: JSONValue?) -> Date? {
        guard let text = value?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if let parsed = LeafyDates.parse(text) { return parsed }
        // Models sometimes leave out the offset: read it as local time.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm"] {
            formatter.dateFormat = format
            if let parsed = formatter.date(from: text) { return parsed }
        }
        return nil
    }

    func text(_ value: JSONValue?, limit: Int) -> String {
        String((value?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }

    static func mood(for tool: String) -> LeafyMood {
        switch tool {
        case "search_notes": return .searching
        case "log_symptom", "log_dose", "add_medication", "add_appointment", "add_question_for_appointment",
             "create_reminder", "create_note", "remember_fact": return .writing
        default: return .working
        }
    }

    static func verbPhrase(_ tool: String) -> String {
        switch tool {
        case "create_note": return "save a note"
        case "remember_fact": return "save a fact"
        case "log_symptom": return "log a symptom"
        case "log_dose": return "log a dose"
        case "add_medication": return "add a medication"
        case "add_appointment": return "add an appointment"
        case "add_question_for_appointment": return "add a question for your appointment"
        case "create_reminder": return "set a reminder"
        case "set_timer": return "set a timer"
        default: return "do something"
        }
    }

    /// "Headache · 6" — the string and number fields of a tool input, for confirmations.
    static func inputSummary(_ input: JSONValue) -> String? {
        let parts = (input.objectValue ?? [:]).sorted { $0.key < $1.key }.compactMap { _, value -> String? in
            switch value {
            case .string(let text): return text
            case .number: return value.stringValue
            case .array(let items): return items.compactMap(\.stringValue).joined(separator: ", ")
            default: return nil
            }
        }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        return String(parts.joined(separator: " · ").prefix(240))
    }
}

// MARK: - Spoken dates and lists

enum AssistantSpoken {
    static func time(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale.current
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// "today", "tomorrow", "yesterday", "on Tuesday", "on December 1".
    static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "today" }
        let startNow = calendar.startOfDay(for: now)
        let startDate = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: startNow, to: startDate).day ?? 0
        if days == 1 { return "tomorrow" }
        if days == -1 { return "yesterday" }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale.current
        formatter.setLocalizedDateFormatFromTemplate((1...6).contains(days) ? "EEEE" : "MMMMd")
        return "on \(formatter.string(from: date))"
    }

    /// "today at 3:00 PM", "on Tuesday at 9:00 AM".
    static func when(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        "\(day(date, now: now, calendar: calendar)) at \(time(date, calendar: calendar))"
    }

    /// The same after "for": "December 30 at 9:00 AM", not "on December 30…".
    static func whenAfterFor(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let full = when(date, now: now, calendar: calendar)
        return full.hasPrefix("on ") ? String(full.dropFirst(3)) : full
    }

    /// "a", "a and b", "a, b and c".
    static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        default: return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
        }
    }

    static func plural(_ count: Int, _ singular: String, _ pluralForm: String? = nil) -> String {
        "\(count) \(count == 1 ? singular : (pluralForm ?? singular + "s"))"
    }
}

extension String {
    /// "Call the pharmacy" → "call the pharmacy" (keeps "MRI", "Dr.").
    var assistantLowerFirst: String {
        guard let first = first, first.isUppercase else { return self }
        let second = dropFirst().first
        if let second, second.isUppercase || second == "." { return self }
        return first.lowercased() + dropFirst()
    }

    /// "save a note" → "Save a note".
    var assistantCapitalized: String {
        guard let first = first else { return self }
        return first.uppercased() + dropFirst()
    }
}
