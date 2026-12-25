import Foundation
import LeafyCore

/// Deterministic fast-path intent router (pure, offline, well under 5 ms) — the phone version of
/// Rivertide `agent/router.ts`. Turns common spoken commands into a tool call; anything it is unsure
/// about returns nil and goes to the agent. App names, medications and contacts must match real
/// things, so ordinary sentences ("I'm going to open up about my feelings") never trigger actions.
public enum IntentRouter {
    /// Utterances longer than this always go to the agent.
    public static let maxLength = 300

    /// Parses one utterance into an intent, or nil when the agent should handle it.
    public static func route(_ raw: String, context: RouterContext) -> RouterIntent? {
        let input = RouterInput(raw: raw, context: context)
        guard !input.text.isEmpty, input.text.count <= maxLength else { return nil }
        for matcher in matchers {
            if let intent = matcher(input) { return intent }
        }
        return nil
    }

    typealias Matcher = (RouterInput) -> RouterIntent?

    static let matchers: [Matcher] = [
        dismiss, answers, timer, appointmentQuestion, reminder, note, rememberFact, addMedication, dose, amendSymptom, symptom,
        whatsNext, summarizeWeek, shareVisitSummary, searchNotes, addAppointment, callOrText, leafyScreen, openThing,
    ]

    // MARK: - Normalising

    private static let prefixes = [
        RX(#"^(?:hey |hi |ok |okay )?(?:leafy|leafie|leafey|rivertide),?\s+"#),
        RX(#"^(?:please|kindly|just|now|so|um|uh|ok|okay|alright|all right|oh|hey|hi|hello),?\s+"#),
        RX(#"^(?:can|could|would|will) you(?: please)?\s+"#),
        RX(#"^(?:i'd like you to|i would like you to|i want you to|i need you to|go ahead and)\s+"#),
    ]
    private static let suffixes = [RX(#",?\s+(?:please|for me|thanks|thank you|right now|now)$"#)]
    private static let quotesRX = RX(#"[“”"]"#)
    private static let apostrophesRX = RX(#"[’‘`]"#)
    private static let endPunctuationRX = RX(#"[.!?…]+$"#)
    private static let dotComRX = RX(#"\b(\w+) dot (com|org|net|io|gov|edu|co|uk|ca|app|ai)\b"#, caseInsensitive: true)
    private static let trailingCommasRX = RX(#"[,]+$"#)

    /// Lowercases, strips politeness/wake words and end punctuation, and joins "youtube dot com".
    public static func normalizeUtterance(_ raw: String) -> String {
        var text = cleanQuotes(raw.lowercased())
        text = endPunctuationRX.replacingAll(in: text, with: "")
        text = joinDotCom(text)
        var changed = true
        while changed {
            let before = text
            for pattern in prefixes { text = pattern.replacingFirst(in: text, with: "") }
            for pattern in suffixes { text = pattern.replacingFirst(in: text, with: "") }
            text = trailingCommasRX.replacingAll(in: text, with: "").trimmed
            changed = text != before
        }
        return text
    }

    /// The utterance with only the wake word and "can you" taken off the front: every word of a message stays.
    static func withoutOpening(_ raw: String) -> String {
        var text = joinDotCom(cleanQuotes(raw.lowercased()))
        var changed = true
        while changed {
            let before = text
            for pattern in prefixes { text = pattern.replacingFirst(in: text, with: "") }
            changed = text != before
        }
        return text
    }

    static func joinDotCom(_ text: String) -> String { dotComRX.replacingAll(in: text, with: "$1.$2") }

    static func cleanQuotes(_ text: String) -> String {
        apostrophesRX.replacingAll(in: quotesRX.replacingAll(in: text, with: ""), with: "'").collapsedSpaces
    }

    // MARK: - Small answers

    private static let dismissRX = RX(#"^(?:never ?mind|nevermind|cancel|cancel that|forget it|forget about it|stop|stop listening|stop talking|nothing|that's all|that's it|no thanks|no thank you|i'm done|done|go away|close|bye|goodbye|good bye)$"#)

    static func dismiss(_ input: RouterInput) -> RouterIntent? {
        dismissRX.test(input.text) ? .dismiss : nil
    }

    private static let timeRX = RX(#"^(?:what(?:'s| is)\s+)?(?:the\s+)?(?:current\s+)?time(?:\s+(?:is it|now|right now))?$|^what time is it(?: now| right now)?$|^(?:do you know|tell me) what time it is$"#)
    private static let dateRX = RX(#"^what(?:'s| is)\s+(?:the\s+|today's\s+)?date(?:\s+today)?$|^what (?:day|date) is (?:it|today)(?: today)?$|^what day of the week is it$|^(?:tell me )?today's date$|^what's today$"#)
    private static let helpRX = RX(#"^(?:help|help me|what can you do|what can i say|what can i ask(?: you)?|what do you do|how do (?:i use you|you work)|what are you able to do)$"#)
    private static let thanksRX = RX(#"^(?:thanks|thank you|thank you so much|thanks a lot|thanks leafy|thank you leafy|great thanks|perfect thanks)$"#)
    private static let greetingRX = RX(#"^(?:hi|hello|hey|there|hey there|hi there|hello there|good morning|good afternoon|good evening|hey leafy|hi leafy|hello leafy|leafy)$"#)

    static func answers(_ input: RouterInput) -> RouterIntent? {
        let text = input.text
        if timeRX.test(text) { return .answer(.time) }
        if dateRX.test(text) { return .answer(.date) }
        if helpRX.test(text) { return .answer(.help) }
        if thanksRX.test(text) { return .answer(.thanks) }
        if greetingRX.test(text) { return .answer(.greeting) }
        return nil
    }

    // MARK: - Timers and reminders

    public static let maxTimerMinutes = 1440.0

    private static let timerForRX = RX(#"^(?:set|start|make|create)\s+(?:a\s+|an\s+|the\s+)?timer\s+(?:for\s+)?(.+?)(?:\s+(?:called|named|labeled|for)\s+(.+))?$"#)
    private static let timerFirstRX = RX(#"^(?:set|start|make|create)?\s*(?:a\s+|an\s+)?(.+?)\s+timer(?:\s+(?:called|named|labeled|for)\s+(.+))?$"#)
    private static let timerBareRX = RX(#"^timer\s+(?:for\s+)?(.+)$"#)

    static func timerIntent(_ duration: String, label: String?, input: RouterInput) -> RouterIntent? {
        guard let minutes = TimeGrammar.parseDurationMinutes(duration), minutes > 0, minutes <= maxTimerMinutes else { return nil }
        var fields: [String: JSONValue] = ["minutes": .number(minutes)]
        if let label = label?.trimmed, !label.isEmpty { fields["label"] = .string(input.original(label).sentenceCased) }
        return .tool(AssistantToolCall(name: "set_timer", input: .object(fields)))
    }

    static func timer(_ input: RouterInput) -> RouterIntent? {
        let text = input.text
        if let groups = timerForRX.match(text) {
            let duration = groups[1] ?? ""
            return timerIntent(duration, label: groups[2], input: input)
                ?? timerIntent("\(duration) \(groups[2] ?? "")", label: nil, input: input)
        }
        if let groups = timerFirstRX.match(text) {
            return timerIntent((groups[1] ?? "").replacingOccurrences(of: "-", with: " "), label: groups[2], input: input)
        }
        if let groups = timerBareRX.match(text) { return timerIntent(groups[1] ?? "", label: nil, input: input) }
        return nil
    }

    private static let remindSpokenRX = RX(#"^remind me(?:\s+(?:to|about|that))?\s+(.+)$"#)
    private static let remindSetRX = RX(#"^(?:set|add|create|make)\s+(?:a\s+)?reminder\s+(?:to\s+|for\s+|about\s+|that\s+)?(.+)$"#)
    private static let dailyRX = RX(#"\s+(?:every day|everyday|daily|each day)\b"#)
    private static let subjectConnectorRX = RX(#"^(?:to|about|that)\s+"#)

    static func reminder(_ input: RouterInput) -> RouterIntent? {
        guard let groups = remindSpokenRX.match(input.text) ?? remindSetRX.match(input.text), var spoken = groups[1] else { return nil }
        let daily = dailyRX.test(spoken)
        if daily { spoken = dailyRX.replacingAll(in: spoken, with: "").collapsedSpaces }
        guard let when = TimeGrammar.extractWhen(spoken, now: input.context.now, calendar: input.context.calendar) else { return nil }
        let subject = subjectConnectorRX.replacingFirst(in: when.rest, with: "").trimmed
        var fields: [String: JSONValue] = [
            "text": .string(subject.isEmpty ? "Reminder" : input.originalToEnd(subject).sentenceCased),
            "dueAt": .string(LeafyDates.iso(when.at)),
        ]
        if daily { fields["repeat"] = "daily" }
        return .tool(AssistantToolCall(name: "create_reminder", input: .object(fields)))
    }

    // MARK: - Notes and facts

    private static let noteRX = RX(#"^(?:new note|take a note|make a note|add a note|create a note|start a note|save a note|jot (?:this |that )?down|write (?:this |that )?down|note to self)\s*[:,-]?\s*(?:that\s+|saying\s+|to say\s+)?(.+)$"#)

    static func note(_ input: RouterInput) -> RouterIntent? {
        guard let groups = noteRX.match(input.text), let body = groups[1]?.trimmed, !body.isEmpty else { return nil }
        return .tool(AssistantToolCall(name: "create_note", input: ["body": .string(input.originalToEnd(body).sentenceCased)]))
    }

    private static let rememberRX = RX(#"^(?:please )?(?:remember|don't forget|keep in mind|make a note|save the fact) that (.+)$|^remember (?!to\b|me\b|when\b|what\b|where\b|how\b|who\b|if\b|why\b)(.+)$"#)
    private static let factSplitRX = RX(#"^(?:my |our |the )?(.+?)(?:'s| is| are| was) (.+)$"#)

    static func rememberFact(_ input: RouterInput) -> RouterIntent? {
        guard let groups = rememberRX.match(input.text), let spoken = (groups[1] ?? groups[2])?.trimmed, !spoken.isEmpty else {
            return nil
        }
        let original = input.originalToEnd(spoken)
        var label: String
        var value: String
        if let parts = factSplitRX.match(spoken), let rawLabel = parts[1], let rawValue = parts[2],
           rawLabel.split(separator: " ").count <= 5 {
            label = input.original(rawLabel).sentenceCased
            value = input.originalToEnd(rawValue).sentenceCased
        } else {
            label = Note.title(from: original, maxWords: 4)
            value = original.sentenceCased
        }
        if label.isEmpty { label = "Something to remember" }
        if value.isEmpty { value = original }
        return .tool(AssistantToolCall(name: "remember_fact", input: ["label": .string(label), "value": .string(value)]))
    }

    // MARK: - Leafy screens, apps and links

    private static let screenRX = RX(#"^(?:open|show|show me|go to|take me to|bring up|view|see|pull up|switch to)(?: up)? (?:my |the |leafy's |leafy )?(today|home|journal|health journal|symptoms?|symptom log|medications?|meds|pills|medicines?|appointments?|visits|chat|chats|conversations|notes|reminders|memory|facts|settings|preferences)(?: (?:page|tab|screen|section|list|view))?(?: in leafy)?$"#)
    private static let screenNames: [String: RouterScreen] = [
        "today": .today, "home": .today, "journal": .journal, "health journal": .journal,
        "symptom": .symptoms, "symptoms": .symptoms, "symptom log": .symptoms,
        "medication": .medications, "medications": .medications, "meds": .medications, "pills": .medications,
        "medicine": .medications, "medicines": .medications,
        "appointment": .appointments, "appointments": .appointments, "visits": .appointments,
        "chat": .chat, "chats": .chat, "conversations": .chat,
        "notes": .notes, "reminders": .notes, "memory": .memory, "facts": .memory,
        "settings": .settings, "preferences": .settings,
    ]

    static func leafyScreen(_ input: RouterInput) -> RouterIntent? {
        if input.text == "open leafy" || input.text == "show leafy" { return .openScreen(.today) }
        guard let groups = screenRX.match(input.text), let name = groups[1], let screen = screenNames[name] else { return nil }
        return .openScreen(screen)
    }

    private static let urlRX = RX(#"^(?:open|go to|visit|load|pull up|show)\s+(?:the\s+)?(?:website\s+|site\s+|page\s+)?((?:https?://)?(?:[a-z0-9-]+\.)+[a-z]{2,}(?:/\S*)?)$"#)
    private static let appRX = RX(#"^(?:open|launch|start|run|bring up|pull up|switch to|go to|show)\s+(?:up\s+)?(.+?)(?:\s+app(?:lication)?)?$"#)

    static func openThing(_ input: RouterInput) -> RouterIntent? {
        if let groups = urlRX.match(input.text), let link = groups[1] {
            if link.hasPrefix("http://") { return nil } // https only; the agent explains
            let url = link.hasPrefix("https://") ? link : "https://\(link)"
            return .tool(AssistantToolCall(name: "open_url", input: ["url": .string(url)]))
        }
        guard let groups = appRX.match(input.text), let name = groups[1] else { return nil }
        let key = input.context.resolveApp(name)
            ?? (name.hasPrefix("the ") || name.hasPrefix("my ") ? input.context.resolveApp(String(name.drop(while: { $0 != " " }).dropFirst())) : nil)
        guard let key else { return nil }
        return .tool(AssistantToolCall(name: "open_app", input: ["app": .string(key)]))
    }
}

/// One utterance as the matchers see it: normalised text plus the original words for casing.
struct RouterInput {
    let raw: String
    let text: String
    /// Like `text`, but with every word up to the end, for messages to other people.
    let fullText: String
    let context: RouterContext
    private let cleanedRaw: String

    /// Politeness to Leafy at the end of a request, not part of what to write down. Apart from "please" it
    /// has to be set apart: "buy milk, thanks", but "pick up my pills for me". The Mac app does the same.
    private static let politeEndRX = RX(#"^(?:,?\s+please|[,.!?…]+\s+(?:for me|thanks|thank you|right now|now))*[.!?…]*$"#, caseInsensitive: true)
    private static let endPunctuationRX = RX(#"[.!?…]+$"#)

    init(raw: String, context: RouterContext) {
        self.raw = raw
        self.context = context
        text = IntentRouter.normalizeUtterance(raw)
        fullText = IntentRouter.withoutOpening(raw)
        cleanedRaw = IntentRouter.joinDotCom(IntentRouter.cleanQuotes(raw))
    }

    /// The fragment as the person said (or typed) it, keeping capitals ("dr. rao" → "Dr. Rao").
    func original(_ fragment: String) -> String {
        let trimmedFragment = fragment.trimmed
        guard !trimmedFragment.isEmpty,
              let range = cleanedRaw.range(of: trimmedFragment, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return trimmedFragment
        }
        return String(cleanedRaw[range])
    }

    /// `original` for the last part of an utterance. It puts back words that were cleaned off the end as
    /// politeness but belong there: "say thank you" keeps its "thank you", "buy milk, thanks" doesn't.
    func originalToEnd(_ fragment: String) -> String {
        let body = Self.endPunctuationRX.replacingFirst(in: fragment.trimmed, with: "")
        guard text.hasSuffix(fragment.trimmed), let range = lastRange(of: body) else { return original(fragment) }
        let rest = String(cleanedRaw[range.upperBound...])
        let kept = Self.politeEndRX.test(rest) ? "" : Self.endPunctuationRX.replacingFirst(in: rest, with: "")
        return cleanedRaw[range] + kept
    }

    /// The end of `fullText` exactly as it was said or typed.
    func originalMessage(_ message: String) -> String {
        lastRange(of: message).map { String(cleanedRaw[$0]) } ?? message.trimmed
    }

    private func lastRange(of fragment: String) -> Range<String.Index>? {
        cleanedRaw.range(of: fragment.trimmed, options: [.caseInsensitive, .diacriticInsensitive, .backwards])
    }
}
