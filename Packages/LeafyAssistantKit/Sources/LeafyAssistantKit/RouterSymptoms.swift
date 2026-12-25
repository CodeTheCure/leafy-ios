import Foundation

/// Symptom words and spoken severities ("really bad", "it's a 6", "7 out of 10").
public enum RouterSymptoms {
    /// Spoken word → display name. Declarative sentences ("I have …") only log known symptoms.
    static let vocabulary: [String: String] = [
        "headache": "Headache", "headaches": "Headache", "migraine": "Migraine", "migraines": "Migraine",
        "nausea": "Nausea", "nauseous": "Nausea", "nauseated": "Nausea", "queasy": "Nausea", "sick to my stomach": "Nausea",
        "vomiting": "Vomiting", "throwing up": "Vomiting",
        "fatigue": "Fatigue", "tired": "Fatigue", "tiredness": "Fatigue", "exhausted": "Fatigue", "exhaustion": "Fatigue",
        "worn out": "Fatigue", "wiped out": "Fatigue",
        "dizzy": "Dizziness", "dizziness": "Dizziness", "lightheaded": "Dizziness", "light headed": "Dizziness",
        "pain": "Pain", "neuropathy": "Neuropathy", "tingling": "Tingling", "pins and needles": "Tingling",
        "numbness": "Numbness", "numb": "Numbness",
        "constipation": "Constipation", "constipated": "Constipation", "diarrhea": "Diarrhea", "diarrhoea": "Diarrhea",
        "mouth sores": "Mouth sores", "sore mouth": "Mouth sores", "sore throat": "Sore throat",
        "cough": "Cough", "coughing": "Cough",
        "shortness of breath": "Shortness of breath", "short of breath": "Shortness of breath",
        "fever": "Fever", "a fever": "Fever", "temperature": "Fever", "chills": "Chills",
        "insomnia": "Insomnia", "trouble sleeping": "Trouble sleeping",
        "anxiety": "Anxiety", "anxious": "Anxiety",
        "brain fog": "Brain fog", "foggy": "Brain fog", "chemo brain": "Brain fog",
        "memory problems": "Memory problems", "forgetful": "Forgetfulness", "forgetfulness": "Forgetfulness",
        "rash": "Rash", "itching": "Itching", "itchy": "Itching",
        "hot flashes": "Hot flashes", "hot flash": "Hot flashes", "night sweats": "Night sweats",
        "loss of appetite": "Loss of appetite", "no appetite": "Loss of appetite", "poor appetite": "Loss of appetite",
        "swelling": "Swelling", "cramps": "Cramps", "cramping": "Cramps",
        "heartburn": "Heartburn", "acid reflux": "Heartburn", "reflux": "Heartburn",
        "bloating": "Bloating", "bloated": "Bloating",
        "muscle aches": "Muscle aches", "body aches": "Body aches", "aches": "Aches", "aching": "Aches",
        "joint pain": "Joint pain", "hair loss": "Hair loss", "weakness": "Weakness", "weak": "Weakness",
        "dry mouth": "Dry mouth", "taste changes": "Taste changes", "metallic taste": "Taste changes",
        "hiccups": "Hiccups", "sleepy": "Sleepiness", "drowsy": "Sleepiness", "sleepiness": "Sleepiness",
        "blurred vision": "Blurred vision", "blurry vision": "Blurred vision",
        "nosebleed": "Nosebleed", "nose bleed": "Nosebleed", "bruising": "Bruising",
        "chest pain": "Chest pain", "confusion": "Confusion", "bleeding": "Bleeding",
    ]

    /// Severity words → 0–10, matching `Severity.value(fromWord:)` in LeafyCore and a few more.
    static let severityWords: [String: Int] = [
        "none": 0, "barely": 1, "very mild": 2, "slight": 2, "a little": 2, "little": 2, "minor": 2, "a bit": 2,
        "mild": 3, "light": 3, "not bad": 3, "not too bad": 3, "not so bad": 3,
        "moderate": 5, "medium": 5, "so so": 5,
        "bad": 7, "pretty bad": 7, "strong": 7, "quite bad": 7,
        "severe": 8, "really bad": 8, "very bad": 8, "terrible": 8, "awful": 8, "horrible": 8, "intense": 8, "so bad": 8,
        "really really bad": 9, "extreme": 9, "very severe": 9,
        "unbearable": 10, "worst": 10, "the worst": 10, "worst ever": 10, "excruciating": 10, "worst possible": 10,
    ]

    /// Leading adjectives that carry a severity ("a really bad headache").
    static let leadingModifiers: [(String, Int?)] = [
        ("really really bad", 9), ("really bad", 8), ("very bad", 8), ("pretty bad", 7), ("a bit of", 2), ("a little bit of", 2),
        ("a little", 2), ("bit of", 2), ("slightly", 2), ("slight", 2), ("minor", 2), ("mildly", 3), ("mild", 3),
        ("moderate", 5), ("unbearable", 10), ("excruciating", 10), ("severe", 8), ("terrible", 8), ("awful", 8),
        ("horrible", 8), ("intense", 8), ("killer", 8), ("bad", 7), ("strong", 7), ("pounding", 7), ("splitting", 7),
        ("nasty", 7), ("throbbing", 7), ("sharp", 7),
        ("really", 7), ("very", 7), ("so", 7), ("super", 7), ("extremely", 8), ("quite", 6), ("pretty", 6),
        ("a", nil), ("an", nil), ("some", nil), ("my", nil), ("the", nil), ("this", nil), ("that", nil),
        ("kind of", nil), ("sort of", nil), ("bit", nil),
    ]

    static let reservedWords: Set<String> = [
        "note", "notes", "reminder", "reminders", "timer", "appointment", "appointments", "question", "questions",
        "medication", "medications", "medicine", "dose", "doses", "pill", "pills", "meds", "fact", "facts",
        "call", "text", "message", "summary", "week", "url", "website",
    ]

    private static let numberWord = #"(\d{1,2}|zero|one|two|three|four|five|six|seven|eight|nine|ten)"#
    private static let severityNumberRX = RX("^" + numberWord + #"(?:\s*(?:out of|/|over)\s*(?:10|ten))?$"#)
    private static let severityFillerRX = RX(#"^(?:it's|it is|its|it was|it feels|feels|about|around|maybe|like|at|level|severity|rated|i'd say|i'd rate it|rate it|probably|is|and|a|an)\s+"#)
    private static let trailingNumberRX = RX(#"^(.+?)[,\s]+(?:and\s+)?(?:(?:it's|it is|its|it was|about|around|maybe|like|at|as|level|severity|rated|i'd say|i'd rate it|rate it|probably)\s+)?(?:an?\s+|a level\s+)?"#
        + numberWord + #"(?:\s*(?:out of|/|over)\s*(?:10|ten))?$"#)
    private static let trailingWordRX: RX = {
        let words = severityWords.keys.sorted { $0.count > $1.count }.map { NSRegularExpression.escapedPattern(for: $0) }
        return RX(#"^(.+?)[,\s]+(?:(?:and|it's|it is|its|it was|it feels|feels|is|as)\s+)*("# + words.joined(separator: "|") + ")$")
    }()
    private static let trailingTimeRX = RX(#"\s+(?:today|tonight|right now|now|again|all day|this morning|this afternoon|this evening|since yesterday|since last night|since this morning|lately|still|too|as well)$"#)
    private static let genericRX = RX(#"^(?:[a-z]+ ){0,2}(?:pain|aches?|cramps|cramping|sores|swelling|numbness|tingling|rash|soreness)$"#)
    private static let compoundAcheRX = RX(#"^[a-z]+aches?$"#)
    private static let painInRX = RX(#"^(?:pain|aching|soreness) in (?:my |the )?([a-z]+)$"#)

    /// Severity 0–10 for a phrase like "really bad", "a 6", "7 out of 10", or nil.
    public static func severity(from phrase: String) -> Int? {
        var text = phrase.trimmed.lowercased().collapsedSpaces
        if let word = severityWords[text] { return word }
        var changed = true
        while changed {
            let next = severityFillerRX.replacingFirst(in: text, with: "")
            changed = next != text
            text = next
        }
        if let word = severityWords[text] { return word }
        guard let groups = severityNumberRX.match(text), let value = TimeGrammar.parseNumberWords(groups[1] ?? ""),
              value == value.rounded(), (0...10).contains(Int(value)) else { return nil }
        return Int(value)
    }

    /// "a headache, it's a 6" → ("a headache", 6); "nausea really bad" → ("nausea", 8).
    static func splitSeverity(_ text: String) -> (phrase: String, severity: Int?) {
        if let groups = trailingNumberRX.match(text), let value = TimeGrammar.parseNumberWords(groups[2] ?? ""),
           value == value.rounded(), (0...10).contains(Int(value)) {
            return ((groups[1] ?? "").trimmed, Int(value))
        }
        if let groups = trailingWordRX.match(text), let word = groups[2], let value = severityWords[word] {
            return ((groups[1] ?? "").trimmed, value)
        }
        return (text, nil)
    }

    /// "a really bad headache today" → ("headache", 8).
    static func cleanPhrase(_ raw: String) -> (phrase: String, severity: Int?) {
        var text = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:")).collapsedSpaces
        var severity: Int?
        var changed = true
        while changed {
            changed = false
            let stripped = trailingTimeRX.replacingAll(in: text, with: "")
            if stripped != text {
                text = stripped
                changed = true
            }
            for (modifier, value) in leadingModifiers where text.hasPrefix(modifier + " ") {
                text = String(text.dropFirst(modifier.count + 1))
                if let value { severity = max(severity ?? 0, value) }
                changed = true
                break
            }
        }
        return (text.trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:")), severity)
    }

    /// Display name for a known symptom phrase ("nauseous" → "Nausea", "back pain" → "Back pain").
    public static func canonical(_ phrase: String) -> String? {
        let text = phrase.lowercased().collapsedSpaces
        if let known = vocabulary[text] { return known }
        if let groups = painInRX.match(text), let part = groups[1] { return "\(part) pain".sentenceCased }
        if genericRX.test(text) || compoundAcheRX.test(text) { return text.sentenceCased }
        return nil
    }

    /// Whether a free phrase is acceptable as a symptom name after "log …" (short, no digits, no
    /// words that belong to other tools).
    static func isPlausibleName(_ phrase: String) -> Bool {
        let words = phrase.split(separator: " ").map(String.init)
        guard (1...5).contains(words.count) else { return false }
        if phrase.rangeOfCharacter(from: .decimalDigits) != nil { return false }
        return !words.contains { reservedWords.contains($0) }
    }

    /// Parses a symptom phrase. With `requireKnown`, unknown phrases return nil.
    static func parse(_ text: String, requireKnown: Bool, requireSeverity: Bool = false) -> (symptom: String, severity: Int?)? {
        let split = splitSeverity(text)
        let cleaned = cleanPhrase(split.phrase)
        guard !cleaned.phrase.isEmpty else { return nil }
        let severity = split.severity ?? cleaned.severity
        if requireSeverity && severity == nil { return nil }
        if let known = canonical(cleaned.phrase) { return (known, severity) }
        guard !requireKnown, isPlausibleName(cleaned.phrase) else { return nil }
        return (cleaned.phrase.sentenceCased, severity)
    }
}
