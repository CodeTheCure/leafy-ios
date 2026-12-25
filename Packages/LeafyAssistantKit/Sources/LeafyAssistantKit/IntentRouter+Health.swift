import Foundation
import LeafyCore

// Health journal matchers: symptoms, doses, appointments, "what's next", weekly summary.
extension IntentRouter {
    // MARK: - Symptoms

    private static let explicitSymptomRX = RX(#"^(log|record|track|add|enter|save|note down)(?: that)?\s+(.+)$"#)
    private static let symptomKeywordRX = RX(#"^(?:a |my |new |a new )?symptoms?(?: of| for| called)?\s*[:,-]?\s*"#)
    private static let declarativeRX = RX(#"^(?:i have|i've got|i have got|i got|i'm having|i am having|i feel|i'm feeling|i am feeling|i'm getting|i am getting|i think i have|i think i'm getting|i've been having|i have been having|i've had|having|feeling|got)\s+(.+)$"#)
    private static let possessiveRX = RX(#"^my (.+?)(?:'s| is| feels| has been| is getting| got| seems| was) (.+)$"#)
    private static let thatIHaveRX = RX(#"^that (?:i (?:have|feel|am having|'m having|got|had)|i'm (?:having|feeling))\s+"#)

    static func symptom(_ input: RouterInput) -> RouterIntent? {
        let text = input.text
        if let groups = explicitSymptomRX.match(text), let verb = groups[1], var rest = groups[2] {
            let keyword = symptomKeywordRX.test(rest)
            rest = symptomKeywordRX.replacingFirst(in: rest, with: "")
            let mustSaySymptom = ["add", "enter", "save", "note down"].contains(verb)
            if mustSaySymptom && !keyword { return nil }
            if thatIHaveRX.test(rest) { rest = thatIHaveRX.replacingFirst(in: rest, with: "") }
            // Only "log …" (or an explicit "symptom") accepts names Leafy doesn't know yet.
            let requireKnown = !(verb == "log" || keyword)
            guard let parsed = RouterSymptoms.parse(rest, requireKnown: requireKnown) else { return nil }
            return symptomIntent(parsed.symptom, severity: parsed.severity)
        }
        if let groups = declarativeRX.match(text), let rest = groups[1],
           let parsed = RouterSymptoms.parse(rest, requireKnown: true) {
            return symptomIntent(parsed.symptom, severity: parsed.severity)
        }
        if let groups = possessiveRX.match(text), let phrase = groups[1], let tail = groups[2],
           let severity = RouterSymptoms.severity(from: tail) {
            let cleaned = RouterSymptoms.cleanPhrase(phrase)
            guard let name = RouterSymptoms.canonical(cleaned.phrase) else { return nil }
            return symptomIntent(name, severity: severity)
        }
        if let parsed = RouterSymptoms.parse(text, requireKnown: true, requireSeverity: true) {
            return symptomIntent(parsed.symptom, severity: parsed.severity)
        }
        return nil
    }

    static func symptomIntent(_ name: String, severity: Int?) -> RouterIntent {
        var fields: [String: JSONValue] = ["symptom": .string(name)]
        if let severity { fields["severity"] = .number(Double(Severity.clamp(severity))) }
        return .tool(AssistantToolCall(name: "log_symptom", input: .object(fields)))
    }

    // MARK: - Doses

    private static let tookRX = RX(#"^(?:i )?(?:just |already |have just |'ve just )?(?:took|have taken|'ve taken|i've taken|taken|swallowed)(?: all| both)?(?: of)?(?: my| the| a| an| this| tonight's| this morning's| today's)? (.+)$"#)
    private static let skippedRX = RX(#"^(?:i )?(?:skipped|missed|didn't take|did not take|forgot to take|have skipped|'ve skipped)(?: my| the| a| an| tonight's| this morning's| today's)? (.+)$"#)
    private static let markTakenRX = RX(#"^(?:mark|log|record)(?: that i took)?(?: my| the| a)? (.+?)(?: as)? (?:taken|done)$"#)
    private static let logDoseRX = RX(#"^(?:log|record)(?: a| my| the)? (?:dose|doses)(?: of)?(?: my| the)? (.+)$"#)
    private static let logMedRX = RX(#"^(?:log|record)(?: my| the)? (.+)$"#)
    private static let doseTrailingRX = RX(#"\s+(?:just now|right now|now|already|today|tonight|this morning|this afternoon|this evening|earlier|on time|late|a little late|a bit late|with (?:food|breakfast|lunch|dinner|water|a meal))$"#)
    private static let genericDoseRX = RX(#"(?:^|\s)(?:pills?|tablets?|capsules?|doses?|meds|medications?|medicines?|medicine|shots?|injections?)$"#)
    private static let periodRX = RX(#"^(morning|afternoon|evening|night|nighttime|bedtime|noon|lunchtime|lunch|breakfast|dinner|dinnertime)$"#)
    private static let periodNames: [String: String] = [
        "morning": "morning", "breakfast": "morning", "afternoon": "afternoon", "noon": "afternoon", "lunch": "afternoon",
        "lunchtime": "afternoon", "evening": "evening", "dinner": "evening", "dinnertime": "evening",
        "night": "night", "nighttime": "night", "bedtime": "night",
    ]

    static func dose(_ input: RouterInput) -> RouterIntent? {
        let text = input.text
        if let groups = tookRX.match(text), let rest = groups[1] { return doseIntent(rest, status: "taken", input: input, mustBeMedication: false) }
        if let groups = skippedRX.match(text), let rest = groups[1] { return doseIntent(rest, status: "skipped", input: input, mustBeMedication: false) }
        if let groups = markTakenRX.match(text), let rest = groups[1] { return doseIntent(rest, status: "taken", input: input, mustBeMedication: false) }
        if let groups = logDoseRX.match(text), let rest = groups[1] { return doseIntent(rest, status: "taken", input: input, mustBeMedication: true) }
        if let groups = logMedRX.match(text), let rest = groups[1] { return doseIntent(rest, status: "taken", input: input, mustBeMedication: true) }
        return nil
    }

    /// "ondansetron", "8 o'clock pills", "morning meds", "pills" → a `log_dose` call, or nil.
    static func doseIntent(_ spoken: String, status: String, input: RouterInput, mustBeMedication: Bool) -> RouterIntent? {
        var phrase = spoken.trimmed
        var changed = true
        while changed {
            let next = doseTrailingRX.replacingAll(in: phrase, with: "").trimmed
            changed = next != phrase
            phrase = next
        }
        let generic = genericDoseRX.test(phrase)
        let core = genericDoseRX.replacingAll(in: phrase, with: "").trimmed
        var fields: [String: JSONValue] = [:]
        if status != "taken" { fields["status"] = .string(status) }

        if !core.isEmpty, let medication = resolveMedication(core, context: input.context) {
            fields["medication"] = .string(medication.name)
            fields["medicationId"] = .string(medication.id)
            return .tool(AssistantToolCall(name: "log_dose", input: .object(fields)))
        }
        guard generic else { return nil }
        if core.isEmpty || core == "all" || core == "all my" {
            return .tool(AssistantToolCall(name: "log_dose", input: .object(fields)))
        }
        let timeWords = core.hasPrefix("the ") ? String(core.dropFirst(4)) : core
        if let period = periodRX.match(timeWords)?[1].flatMap({ periodNames[$0] }) {
            fields["period"] = .string(period)
            return .tool(AssistantToolCall(name: "log_dose", input: .object(fields)))
        }
        if let clock = TimeGrammar.parseClock(timeWords),
           let scheduled = TimeGrammar.nearestOccurrence(of: clock, to: input.context.now, calendar: input.context.calendar) {
            fields["scheduledFor"] = .string(LeafyDates.iso(scheduled))
            return .tool(AssistantToolCall(name: "log_dose", input: .object(fields)))
        }
        return nil
    }

    /// Tries the whole phrase, then shorter leading parts ("ondansetron with breakfast" → "ondansetron").
    static func resolveMedication(_ phrase: String, context: RouterContext) -> RouterMedication? {
        let words = phrase.split(separator: " ").map(String.init)
        guard !words.isEmpty, words.count <= 6 else { return nil }
        for length in stride(from: words.count, through: 1, by: -1) {
            if let found = context.resolveMedication(words[..<length].joined(separator: " ")) { return found }
        }
        return nil
    }

    // MARK: - Appointments

    private static let addQuestionRX = RX(#"^(?:add|put|save)(?: a| this| another| one more)? question (?:for|to|on) (?:my |the )?(?:next )?(appointment|visit|doctor|oncologist|nurse|care team|dr\.? [a-z]+|doctor [a-z]+)(?:'s (?:appointment|visit))?(?: list)?\s*[:,-]?\s*(?:that says |saying )?(.+)$"#)
    private static let questionForRX = RX(#"^question for (?:my |the )?(?:next )?(appointment|visit|doctor|oncologist|nurse|care team|dr\.? [a-z]+)\s*[:,-]?\s*(.+)$"#)
    private static let askDoctorRX = RX(#"^(?:remind me to |i want to |i need to |i should |i'd like to |don't let me forget to |make sure i )?ask (?:the |my )?(doctor|oncologist|nurse|care team|dr\.? [a-z]+|doctor [a-z]+)(?: at (?:my |the )?(?:next )?(?:appointment|visit))? (about|if|whether|why|how|what|when|where|which|who|is|can|should|for)\b ?(.*)$"#)
    private static let questionWordRX = RX(#"^(?:is|are|can|could|should|would|will|do|does|did|what|why|how|when|where|which|who|am)\b"#)
    private static let genericRecipients: Set<String> = ["appointment", "visit", "doctor", "oncologist", "nurse", "care team"]

    static func appointmentQuestion(_ input: RouterInput) -> RouterIntent? {
        let text = input.text
        var recipient: String?
        var question: String?
        if let groups = addQuestionRX.match(text) ?? questionForRX.match(text) {
            recipient = groups[1]
            question = groups[2]
        } else if let groups = askDoctorRX.match(text), let connector = groups[2] {
            recipient = groups[1]
            let rest = groups[3]?.trimmed ?? ""
            switch connector {
            case "about": question = rest
            case "for": question = rest.isEmpty ? nil : "Can I have \(rest)"
            default: question = rest.isEmpty ? nil : "\(connector) \(rest)"
            }
        }
        guard var spoken = question?.trimmed, !spoken.isEmpty else { return nil }
        spoken = input.original(spoken).sentenceCased
        if questionWordRX.test(spoken.lowercased()), !spoken.hasSuffix("?"), !spoken.hasSuffix(".") { spoken += "?" }
        var fields: [String: JSONValue] = ["question": .string(spoken)]
        if let recipient, !genericRecipients.contains(recipient) {
            fields["appointment"] = .string(input.original(recipient).sentenceCased)
        }
        return .tool(AssistantToolCall(name: "add_question_for_appointment", input: .object(fields)))
    }

    private static let addAppointmentRX = RX(#"^(?:add|schedule|make|create|set up|book|put in|save)(?: an| a| my| another| the)? (?:new )?((?:[a-z']+ )?(?:appointment|visit|appt))\s+(.+)$"#)
    private static let withRX = RX(#"^with\s+"#)
    private static let locationSplitRX = RX(#"^(.*?)\s+(?:at|in)\s+(?:the\s+)?(.+)$"#)

    static func addAppointment(_ input: RouterInput) -> RouterIntent? {
        guard let groups = addAppointmentRX.match(input.text), let kind = groups[1], let rest = groups[2],
              let when = TimeGrammar.extractWhen(rest, now: input.context.now, calendar: input.context.calendar) else { return nil }
        var details = when.rest.trimmed
        if details == "for" { details = "" }
        if details.hasPrefix("for ") { details = String(details.dropFirst(4)) }
        var provider = ""
        var location = ""
        if withRX.test(details) {
            let afterWith = withRX.replacingFirst(in: details, with: "")
            if let parts = locationSplitRX.match(afterWith) {
                provider = parts[1] ?? ""
                location = parts[2] ?? ""
            } else {
                provider = afterWith
            }
        } else if let parts = locationSplitRX.match(" " + details), (parts[1] ?? "").isEmpty {
            location = parts[2] ?? ""
        } else if !details.isEmpty {
            return nil // words we don't understand — let the agent read them
        }
        let kindWord = kind == "appt" ? "appointment" : kind
        let title = provider.isEmpty ? input.original(kindWord).sentenceCased : "\(input.original(kindWord).sentenceCased) with \(input.original(provider))"
        var fields: [String: JSONValue] = ["title": .string(title), "startsAt": .string(LeafyDates.iso(when.at))]
        if !provider.isEmpty { fields["provider"] = .string(input.original(provider).sentenceCased) }
        if !location.isEmpty { fields["location"] = .string(input.original(location).sentenceCased) }
        return .tool(AssistantToolCall(name: "add_appointment", input: .object(fields)))
    }

    // MARK: - What's next, weekly summary, visit summary, search

    private static let whatsNextPatterns: [RX] = [
        RX(#"^what(?:'s|s| is| are)? (?:next|up next|coming up|on (?:my |the )?(?:schedule|agenda|calendar|plate)(?: today| for today)?|my (?:schedule|plan|agenda)(?: for)?(?: today)?|left (?:for )?today|the plan(?: for today)?|my plan)$"#),
        RX(#"^what (?:do|have) i (?:got |have |got going )?(?:going on |on |left |coming up |scheduled |planned )?(?:today|next|now|for today|this afternoon|this evening|tonight|tomorrow|coming up|left)$"#),
        RX(#"^what should i (?:do|take) (?:next|now)$"#),
        RX(#"^what do i need to (?:do|take)(?: today| next| now)?$"#),
        RX(#"^(?:what's|what is) (?:the |my )?plan(?: for today)?$"#),
        RX(#"^what's on today$"#),
    ]
    private static let nextThingRX = RX(#"^(?:when(?:'s| is)|when do i (?:take|have)|what(?:'s| is)|tell me) (?:my |the )?next (dose|doses|pill|pills|medication|medicine|meds|appointment|visit|reminder|thing)$|^next (dose|appointment|reminder)$"#)
    private static let anyRX = RX(#"^(?:do i have|are there|is there) any(?:thing)? (appointments?|reminders?|doses?|pills|meds)?(?: (?:today|tomorrow|this week|coming up|left|soon|due|scheduled))*$"#)
    private static let aboutNames: [String: String] = [
        "dose": "doses", "doses": "doses", "pill": "doses", "pills": "doses", "medication": "doses", "medicine": "doses",
        "meds": "doses", "appointment": "appointments", "appointments": "appointments", "visit": "appointments",
        "reminder": "reminders", "reminders": "reminders",
    ]

    static func whatsNext(_ input: RouterInput) -> RouterIntent? {
        let text = input.text
        if whatsNextPatterns.contains(where: { $0.test(text) }) {
            return .tool(AssistantToolCall(name: "whats_next", input: ["about": "all"]))
        }
        if let groups = nextThingRX.match(text) {
            let noun = groups[1] ?? groups[2] ?? ""
            return .tool(AssistantToolCall(name: "whats_next", input: ["about": .string(aboutNames[noun] ?? "all")]))
        }
        if let groups = anyRX.match(text) {
            let noun = groups[1] ?? ""
            return .tool(AssistantToolCall(name: "whats_next", input: ["about": .string(aboutNames[noun] ?? "all")]))
        }
        return nil
    }

    private static let weekPatterns: [RX] = [
        RX(#"^how (?:was|did|has|is) my (?:week|last week|past week)(?: been| go| going)?$"#),
        RX(#"^(?:summarize|summarise|recap|review) (?:my |the |this )?(?:week|past week|last week|last 7 days|last seven days|past seven days|past 7 days)$"#),
        RX(#"^(?:give me |show me |what's |what is )?(?:a |my |the )?(?:weekly|week's|week) (?:summary|recap|report)$"#),
        RX(#"^how (?:have|am) i (?:been )?doing(?: this week| lately| recently| this past week)?$"#),
        RX(#"^(?:give me )?(?:a )?(?:summary|recap) of (?:my |the |this )?(?:week|past week|last week)$"#),
    ]

    static func summarizeWeek(_ input: RouterInput) -> RouterIntent? {
        weekPatterns.contains { $0.test(input.text) }
            ? .tool(AssistantToolCall(name: "summarize_week", input: ["days": 7])) : nil
    }

    private static let visitSummaryRX = RX(#"^(?:share|send|make|create|export|prepare|get|print)(?: me)? (?:my |a |the )?(?:visit|appointment|doctor(?:'s)?|health|journal) summary(?: (?:for|with|to) (?:my |the )?(?:doctor|oncologist|appointment|visit|care team|nurse))?$|^(?:share|send) (?:my |a |the )?(?:summary|journal) (?:with|to|for) (?:my |the )?(?:doctor|oncologist|care team|nurse)$"#)

    static func shareVisitSummary(_ input: RouterInput) -> RouterIntent? {
        visitSummaryRX.test(input.text) ? .tool(AssistantToolCall(name: "share_visit_summary", input: .object([:]))) : nil
    }

    private static let searchPatterns: [RX] = [
        RX(#"^(?:find|search|look for|look up|show me|pull up|get|open)(?: for)? (?:my |the |a |any )?(?:notes?|memories|memory|saved notes) (?:about|on|for|with|that mention|mentioning|regarding|called|named|titled) (.+)$"#),
        RX(#"^(?:search|look through|look in|check|go through) (?:my |the )?(?:notes|memory|journal|documents|stuff|saved things) for (.+)$"#),
        RX(#"^(?:find|look up|search for|look for) (.+?) in (?:my |the )?(?:notes|memory|journal|documents)$"#),
        RX(#"^(?:do i have|is there|have i saved) (?:a |any )?(?:notes?|anything|something)(?: saved)? (?:about|on|for|regarding) (.+)$"#),
        RX(#"^what did i (?:write|save|note|say|jot down) about (.+)$"#),
    ]

    static func searchNotes(_ input: RouterInput) -> RouterIntent? {
        for pattern in searchPatterns {
            if let groups = pattern.match(input.text), let query = groups[1]?.trimmed, !query.isEmpty {
                return .tool(AssistantToolCall(name: "search_notes", input: ["query": .string(input.original(query))]))
            }
        }
        return nil
    }
}
