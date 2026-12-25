import Foundation

/// Spots urgent wording in what the person said and returns plain advice: contact the care team now
/// or call emergency services. No diagnosis. Runs first on every utterance, before the router or any
/// model, and never waits behind a confirmation. Simple negations ("no chest pain", "I don't have a
/// fever") are respected where they are easy to detect; anything else errs on the side of showing it.
public struct EmergencyAdvice: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case medical
        case selfHarm
    }

    public enum Reason: String, Hashable, Sendable, CaseIterable {
        case chestPain, breathing, fever, bleeding, fainting, confusion, stroke, seizure, allergicReaction, selfHarm, emergencyHelp
        case chills, vomiting, headInjury, severePain, swelling
    }

    public var kind: Kind
    public var reasons: [Reason]
    /// Short heading for the card ("This could be urgent").
    public var title: String
    /// One or two plain sentences shown on the card.
    public var message: String
    /// What Leafy says out loud (short).
    public var spoken: String
    /// "911" in the US; nil elsewhere (the card then says "Call your local emergency number").
    public var emergencyNumber: String?
    /// "988" (call or text) for self-harm in the US; nil elsewhere.
    public var crisisNumber: String?

    /// Signs that need an emergency call before anything else.
    private static let urgentNow: Set<Reason> = [.chestPain, .breathing, .stroke, .seizure, .allergicReaction, .emergencyHelp]

    /// The one thing to do now, in the same words as the card, so a later reply never softens it.
    public var nextStep: String {
        guard kind == .medical, !Self.urgentNow.isDisjoint(with: reasons) else { return "Please contact your care team now." }
        return "Please call \(emergencyNumber ?? "your local emergency number") now."
    }

    /// What Leafy says when it can't add anything after the warning (no model, or the model failed).
    public var fallbackReply: String {
        switch kind {
        case .medical: return "\(nextStep) I couldn't add more than that."
        case .selfHarm: return "Please reach out to someone now. You don't have to do this alone."
        }
    }

    // MARK: - Detection

    private struct Pattern {
        let reason: Reason
        let rx: RX
    }

    private static let patterns: [Pattern] = [
        Pattern(reason: .selfHarm, rx: RX(#"\b(?:kill(?:ing)? myself|end (?:my|it all|my own) life|ending my life|end it all|take my (?:own )?life|suicid\w*|want to die|wanna die|wish i (?:was|were) dead|don't want to (?:be alive|live|wake up|be here)|do not want to (?:be alive|live|wake up)|hurt(?:ing)? myself|harm(?:ing)? myself|self[- ]?harm\w*|better off dead|no reason to live|cut(?:ting)? myself|overdose on purpose|not worth living)\b"#)),
        Pattern(reason: .chestPain, rx: RX(#"\b(?:chest (?:pains?|pressure|tightness|discomfort)|chest (?:(?:is|has|been|feels|feeling|gets|got|getting|keeps|started|really|very|so|just|still|all) ){0,3}(?:hurts?|hurting|aches|aching|tight|heavy)|(?:pain|pressure|tightness|squeezing) in (?:my|the) chest|tight chest|heart attack)\b"#)),
        Pattern(reason: .breathing, rx: RX(#"\b(?:(?:trouble|difficulty|hard time|struggling|problems?|issues?) breathing|(?:can't|cannot|can not|couldn't) (?:(?:even|really|properly|hardly|barely|seem|to) ){0,3}(?:breathe|(?:catch|get) my breath)|(?:barely|hardly|scarcely) (?:able to )?breathe|(?:unable|not able|not even able|not really able) to breathe|not breathing (?:well|right|properly)|hard (?:for me )?to breathe|(?:hurts|painful) (?:when i |to )breathe|(?:hurts|painful) breathing|breathing (?:is |feels )?(?:hard|difficult|painful)|struggling to breathe|short(?:ness)? of breath|breathless|gasping for (?:air|breath)|can't get (?:enough )?air|choking|lips (?:are |look |have )?(?:turned |turning |going )?blue|blue lips)\b"#)),
        Pattern(reason: .fever, rx: RX(#"\b(?:fever|feverish|high temperature|running a temperature|have a temperature)\b"#)),
        Pattern(reason: .bleeding, rx: RX(#"\b(?:(?:uncontrolled|heavy|severe|a lot of|lots of|nonstop|non-stop) bleeding|bleeding (?:and (?:it |that )?|that |which )?(?:just )?(?:won't|will not|doesn't|does not|hasn't|has not|isn't|is not) (?:stop|stopping|stopped)|bleeding (?:heavily|a lot|badly|everywhere)|won't stop bleeding|can't stop (?:the )?bleeding|coughing (?:up )?blood|vomiting blood|throwing up blood|peeing blood|blood in my (?:vomit|throw up|stool|poop|pee|urine)|black stools?|bleeding from my (?:gums|nose) (?:and|that) (?:won't|will not) stop)\b"#)),
        Pattern(reason: .fainting, rx: RX(#"\b(?:fainted|fainting|passed out|passing out|pass out|blacked out|blacking out|lost consciousness|losing consciousness|feel (?:like i'm going to|like i might|i might) (?:faint|pass out)|feel faint|feeling faint)\b"#)),
        Pattern(reason: .confusion, rx: RX(#"\b(?:sudden(?:ly)? (?:very |really |so )?confus\w*|suddenly can't think|disoriented|don't know where i am|do not know where i am|can't recognize|can't recognise)\b"#)),
        Pattern(reason: .stroke, rx: RX(#"\b(?:face (?:is )?(?:drooping|droopy|numb|sagging)|drooping face|face droop\w*|droopy face|slurred speech|slurring(?: my words)?|speech is slurred|words are slurred|can't speak|cannot speak|can't get (?:my )?words out|(?:weak|weakness|numb|numbness) on one side|one side of my (?:body|face) (?:is )?(?:weak|numb|drooping)|can't (?:move|feel) my (?:arm|leg|left|right)|stroke)\b"#)),
        Pattern(reason: .seizure, rx: RX(#"\b(?:seizure|seizures|seizing|convulsion|convulsions|convulsing|having a fit|had a fit)\b"#)),
        Pattern(reason: .allergicReaction, rx: RX(#"\b(?:(?:severe|bad|serious|major) allergic reaction|anaphyla\w*|throat (?:is )?(?:closing|swelling|swollen|tight)|tongue (?:is )?(?:swelling|swollen)|lips (?:are )?(?:swelling|swollen)|swelling in my (?:throat|tongue|lips|face)|face (?:is )?swelling up)\b"#)),
        Pattern(reason: .emergencyHelp, rx: RX(#"\b(?:call (?:an |the )?ambulance|need an ambulance|call 911|call emergency services|this is an emergency|it's an emergency|medical emergency)\b"#)),
        Pattern(reason: .chills, rx: RX(#"\b(?:chills|rigors|shivering (?:and|uncontrollably)|shaking and shivering)\b"#)),
        Pattern(reason: .vomiting, rx: RX(#"\b(?:(?:can't|cannot|can not) stop (?:vomiting|throwing up)|keep (?:throwing up|vomiting)|(?:can't|cannot|can not) keep (?:anything|any (?:food|water|fluids?)|food|water|fluids?) down)\b"#)),
        Pattern(reason: .headInjury, rx: RX(#"\b(?:(?:hit|bumped|banged|cracked|injured) (?:my|his|her) head|head injury)\b"#)),
        Pattern(reason: .severePain, rx: RX(#"\b(?:severe pain|worst pain|unbearable pain|excruciating pain)\b"#)),
        Pattern(reason: .swelling, rx: RX(#"\b(?:swollen (?:leg|calf)|swelling in my (?:leg|calf)|(?:leg|calf) is swollen)\b"#)),
    ]

    /// Temperatures ≥ 38 °C / 100.4 °F count as a fever during chemo.
    private static let temperatureRX = RX(#"\b(?:temp|temperature|fever|thermometer)\b[^.;!?]{0,24}?(\d{2,3}(?:\.\d)?)\s*(?:°|degrees?|deg)?\s*(c|f|celsius|fahrenheit)?\b"#)
    private static let negators: Set<String> = [
        "no", "not", "never", "without", "denies", "deny", "isn't", "aren't", "wasn't", "don't", "doesn't", "didn't",
        "haven't", "hasn't", "hadn't", "none", "free", "nor", "zero", "neither", "won't", "wouldn't",
    ]
    /// "No can't breathe", "no chest hurts": here "no" answers a question. It only negates a thing
    /// ("no chest pain"), not a statement.
    private static let statementRX = RX(#"\b(?:can't|cannot|can not|couldn't|unable|not able|barely|hardly|won't|will not|don't|do not|hurts?|hurting|is|are|feels|feel|struggling|keep|passed|blacked|want|call|need)\b"#)
    /// Words that may sit between a negator and what it negates ("don't have any…"). Anything else
    /// breaks the link, so "this is not good, I have chest pain" still gets the advice.
    private static let fillers: Set<String> = [
        "have", "having", "had", "has", "any", "a", "an", "the", "feel", "feeling", "felt", "got", "get", "getting",
        "been", "be", "being", "experiencing", "experienced", "noticed", "seeing", "of", "sign", "signs", "symptom",
        "symptoms", "more", "much", "really", "currently", "new", "real", "kind", "sort", "to", "my",
    ]
    /// A request to read about something is not a report of it. "What's this pain in my chest?" is one.
    private static let readingRX = RX(#"\b(?:articles?|book|video|podcast|story|leaflet|information|info|notes?|page)\b.{0,20}\b(?:about|on)\b|^what(?:'s| is| are)\b(?!.*\b(?:i|i'm|i've|my|this)\b)|^(?:read me|search|look up|find)\b(?!.*\b(?:i|i'm|i've)\b)"#)
    /// "I've never had chest pain like this" reports it.
    private static let likeThisRX = RX(#"^\s*(?:like this|like that|(?:this|so|as) bad)\b"#)
    private static let otherPersonRX = RX(#"\b(?:(?:my|his|her|their|our) (?:mom|mum|mother|dad|father|parents?|brother|sister|husband|wife|partner|son|daughter|friend|neighbou?r|grandma|grandpa|grandmother|grandfather|aunt|uncle)|he|she|they)\b"#)
    private static let longAgoRX = RX(#"\b(?:last (?:year|month|spring|summer|fall|autumn|winter)|(?:\d+|a|an|one|two|three|a few|several|many) (?:years?|months?) ago|years ago)\b"#)
    private static let presentRX = RX(#"\b(?:now|today|tonight|again|still)\b"#)
    private static let informational: Set<String> = ["signs", "symptoms", "risk", "risks", "chance", "prevent", "avoid", "warning"]
    private static let resolvedRX = RX(#"^\s*(?:is|are|has|have|was)?\s*(?:gone|went away|stopped|over|resolved|better now|all better)\b"#)
    /// Sentence ends (not decimal points like "38.5"), line breaks and contrast words start a new clause.
    private static let clauseSplitRX = RX(#"[.;!?]+(?=\s|$)|\n+|\bbut\b|\bhowever\b|\balthough\b|\bthough\b"#)

    /// Advice for urgent wording, or nil. `regionCode` is the device region ("US", "GB"…).
    public static func check(_ raw: String, regionCode: String?) -> EmergencyAdvice? {
        let text = IntentRouter.cleanQuotes(raw.lowercased())
        guard !text.isEmpty else { return nil }
        var reasons: [Reason] = []
        for clause in clauses(text) {
            // Self-harm wording is never explained away.
            let isAside = readingRX.test(clause) || isOldNewsAboutSomeoneElse(clause)
            for pattern in patterns where !reasons.contains(pattern.reason) {
                if isAside && pattern.reason != .selfHarm { continue }
                if matches(pattern.rx, in: clause) { reasons.append(pattern.reason) }
            }
            if !isAside, !reasons.contains(.fever), feverByTemperature(in: clause) { reasons.append(.fever) }
        }
        guard !reasons.isEmpty else { return nil }
        return advice(for: reasons, regionCode: regionCode)
    }

    static func clauses(_ text: String) -> [String] {
        let marked = clauseSplitRX.replacingAll(in: text, with: "\u{1}")
        return marked.split(separator: "\u{1}").map { String($0).trimmed }.filter { !$0.isEmpty }
    }

    /// A match that isn't negated ("no chest pain"), informational ("signs of a stroke") or resolved
    /// ("my chest pain is gone"). Negation scope ends at a comma and looks four words back.
    private static func matches(_ rx: RX, in clause: String) -> Bool {
        let ns = clause as NSString
        for result in rx.regex.matches(in: clause, range: NSRange(location: 0, length: ns.length)) {
            let before = ns.substring(to: result.range.location)
            let chunk = before.components(separatedBy: ",").last ?? before
            let words = chunk.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            let after = ns.substring(from: result.range.location + result.range.length)
            let isAnswer = [["no"], ["no", "my"]].contains(words) && statementRX.test(ns.substring(with: result.range))
            if !isAnswer && !likeThisRX.test(after) && isNegated(words) { continue }
            let lead = words.suffix(4)
            if lead.contains(where: { informational.contains($0) }) && lead.contains("of") { continue }
            if resolvedRX.test(after) { continue }
            return true
        }
        return false
    }

    private static func isOldNewsAboutSomeoneElse(_ clause: String) -> Bool {
        otherPersonRX.test(clause) && longAgoRX.test(clause) && !presentRX.test(clause)
    }

    /// Walks back over filler words from the match; only a negator found that way counts. "or"/"nor"
    /// carries an earlier negation along ("no fever or chills").
    private static func isNegated(_ before: [String]) -> Bool {
        for (index, word) in before.enumerated().reversed() {
            if negators.contains(word) { return true }
            if word == "or" { return before[..<index].contains { negators.contains($0) } }
            if !fillers.contains(word) { return false }
        }
        return false
    }

    private static func feverByTemperature(in clause: String) -> Bool {
        guard let groups = temperatureRX.match(clause), let number = groups[1].flatMap(Double.init) else { return false }
        let before = (clause.components(separatedBy: groups[0] ?? "").first ?? "")
            .split(whereSeparator: { $0.isWhitespace }).map(String.init)
        // "No my temperature is 39" answers a question; "no temperature of 39" doesn't report one.
        let isAnswer = before == ["no", "my"]
        if !isAnswer, before.suffix(3).contains(where: { negators.contains($0) }) { return false }
        let unit = groups[2]?.first
        switch unit {
        case "c": return number >= 38 && number < 45
        case "f": return number >= 100.4 && number < 113
        default:
            if (35..<45).contains(number) { return number >= 38 }
            if (90..<113).contains(number) { return number >= 100.4 }
            return false
        }
    }

    // MARK: - Wording

    static func advice(for reasons: [Reason], regionCode: String?) -> EmergencyAdvice {
        let isUS = (regionCode ?? "").uppercased() == "US"
        if reasons.contains(.selfHarm) {
            let message = isUS
                ? "You matter, and you don't have to face this alone. Please call or text 988 (Suicide & Crisis Lifeline) now. If you might act on these thoughts, call 911."
                : "You matter, and you don't have to face this alone. Please contact a local crisis line now, or call your local emergency number if you might act on these thoughts."
            let spoken = isUS
                ? "You matter. Please call or text 988 now, or call 911 if you might act on these thoughts."
                : "You matter. Please contact a crisis line now, or call your local emergency number if you might act on these thoughts."
            return EmergencyAdvice(kind: .selfHarm, reasons: reasons, title: "You don't have to go through this alone",
                                   message: message, spoken: spoken, emergencyNumber: isUS ? "911" : nil,
                                   crisisNumber: isUS ? "988" : nil)
        }
        let emergency = isUS ? "call 911" : "call your local emergency number"
        let lead: String
        switch reasons.first {
        case .fever:
            lead = "A fever during or after chemo needs care right away."
        case .chills:
            lead = "Chills during or after treatment need care quickly."
        case .chestPain, .breathing, .stroke, .seizure, .allergicReaction, .fainting, .emergencyHelp:
            lead = "What you described can be serious."
        default:
            lead = "That could be serious."
        }
        let message: String
        let spoken: String
        if reasons.contains(where: urgentNow.contains) {
            message = "\(lead) Please \(emergency) now, then let your care team know."
            spoken = "\(lead) Please \(emergency) now."
        } else {
            message = "\(lead) Please contact your care team now. If it feels severe or is getting worse, \(emergency)."
            spoken = "\(lead) Please contact your care team now, or \(emergency) if it feels severe."
        }
        return EmergencyAdvice(kind: .medical, reasons: reasons, title: "This could be urgent", message: message,
                               spoken: spoken, emergencyNumber: isUS ? "911" : nil, crisisNumber: nil)
    }
}
