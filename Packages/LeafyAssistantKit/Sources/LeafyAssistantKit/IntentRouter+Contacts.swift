import Foundation
import LeafyCore

/// Calls and texts. A wrong recipient or a changed message is worse than no shortcut, so anything unclear
/// returns nil and the assistant gets the whole sentence.
extension IntentRouter {
    private static let callRX = RX(#"^(?:call|phone|ring|dial)(?: up)? (.+?)(?: (?:on|at) (?:the |their |her |his )?(?:phone|mobile|cell|cell phone|home|work))?(?: now| back)?$"#)
    private static let giveCallRX = RX(#"^give (.+?) a (?:call|ring)$"#)

    private static let textStart = #"^(?:text|message|send a text to|send a message to|send (?:a )?text message to|sms|send a note to)\s+(.+?)"#
    private static let sayingRX = RX(textStart + #"[:,]?\s+(?:saying|that says|to say|and say|and tell (?:her|him|them))[:,]?\s+(.+)$"#)
    private static let sendSayingRX = RX(#"^send (.+?) a (?:text|message)(?:\s*[:,]\s*|\s+(?:saying|that says|that|to say)\s+)(.+)$"#)
    /// A comma, a colon or "that" may also be part of the message ("mom love you, see you soon", "Maya that works").
    private static let pauseRX = RX(textStart + #"(?:\s*[:,]\s+|\s+that\s+(?=(?:i|we|you|he|she|it|they|there)\b|(?:the|my|our|his|her|their)\s))(.+)$"#)
    private static let bareRX = RX(#"^(?:text|message) (?:my )?(.+)$"#)

    private static let askedRX = RX(#"^(?:(?:hey|hi|ok|okay|please|leafy|leafie|leafey|rivertide),?\s+)*(?:can|could|would|will) you\b"#)
    private static let onlyPoliteRX = RX(#"^(?:please|now|right now|for me)[.!?…]*$"#)
    /// "maya i'm late" is a name and the start of a message, and "battery is low" isn't a name.
    private static let sentenceRX = RX(#"(?:^|\s)(?:\S+(?:'m|'re|'ll|'ve|n't)|i|(?:it|that|he|she|what|there)'s|is|are|was|were|has|have|had|be|been)(?:\s|$)"#)
    private static let titles: Set<String> = [
        "dr", "dr.", "doctor", "nurse", "mr", "mr.", "mrs", "mrs.", "ms", "ms.", "miss", "aunt", "auntie", "uncle",
        "grandma", "grandpa", "cousin", "coach", "pastor",
    ]
    private static let notNames: Set<String> = [
        "me", "you", "it", "that", "this", "him", "her", "them", "us", "back", "off", "later", "now", "someone",
        "somebody", "anyone", "anybody", "everyone", "the", "a", "an", "from", "to", "for", "about", "in", "on", "out",
        "up", "in sick", "it a day", "an ambulance", "size", "sizes", "message", "messages", "text", "texts", "number",
        "numbers", "battery", "screen", "case", "charger", "font", "box", "color",
    ]

    static func callOrText(_ input: RouterInput) -> RouterIntent? {
        text(input) ?? call(input)
    }

    private static func call(_ input: RouterInput) -> RouterIntent? {
        guard let groups = callRX.match(input.text) ?? giveCallRX.match(input.text),
              let name = groups[1].flatMap(contactName) else { return nil }
        return .tool(AssistantToolCall(name: "call_contact", input: ["name": .string(input.original(name))]))
    }

    private static func text(_ input: RouterInput) -> RouterIntent? {
        let said = input.fullText
        if let groups = sayingRX.match(said) ?? sendSayingRX.match(said), let name = groups[1].flatMap(contactName),
           name.split(separator: " ").count <= 2 || isOnePerson(name, input: input), let message = groups[2] {
            return textIntent(name, message: message, input: input)
        }
        let paused = pauseRX.match(said)
        if let name = paused?[1].flatMap(contactName), isOnePerson(name, input: input), let message = paused?[2] {
            return textIntent(name, message: message, input: input)
        }
        guard let rest = bareRX.match(said)?[1] else { return nil }
        return bareText(rest.split(separator: " ").map(String.init), hasPause: paused != nil, input: input)
    }

    /// "Maya I'm late" or "555 0100 I'm late": the name or number first, then the message.
    private static func bareText(_ words: [String], hasPause: Bool, input: RouterInput) -> RouterIntent? {
        guard let numberWords = RouterPhoneNumber.wordCount(in: words), let first = words.first else { return nil }
        let pair = words.prefix(2).joined(separator: " ")
        let nameWords = numberWords > 0 ? numberWords : (input.context.isKnownContact(pair) || titles.contains(first) ? 2 : 1)
        guard words.count > nameWords, let name = contactName(words.prefix(nameWords).joined(separator: " ")) else { return nil }
        // "Ana Lopez, I'm here" and "Zoe running late, sorry" look the same unless Leafy knows the name.
        let isSure = !hasPause || nameWords > 1 || input.context.isKnownContact(name) || startsASentence(words[1])
        guard isSure else { return nil }
        return textIntent(name, message: words.dropFirst(nameWords).joined(separator: " "), input: input)
    }

    private static func startsASentence(_ word: String) -> Bool { sentenceRX.test(word) }

    private static func textIntent(_ name: String, message: String, input: RouterInput) -> RouterIntent? {
        guard !message.trimmed.isEmpty, !onlyPoliteRX.test(message.trimmed) else { return nil }
        var body = input.originalMessage(message)
        // The question was for Leafy: "Can you text Maya I'm late?"
        if body.hasSuffix("?"), askedRX.test(input.raw.lowercased()) { body = String(body.dropLast()) }
        return .tool(AssistantToolCall(name: "text_contact", input: [
            "name": .string(input.original(name)), "message": .string(body.sentenceCased),
        ]))
    }

    /// One word, a whole phone number, a title and a name, or someone in the contacts.
    private static func isOnePerson(_ name: String, input: RouterInput) -> Bool {
        let words = name.split(separator: " ").map(String.init)
        if words.count == 1 || input.context.isKnownContact(name) { return true }
        return words.count == 2 && titles.contains(words[0]) || RouterPhoneNumber.wordCount(in: words) == words.count
    }

    /// A plausible contact name or phone number, or nil ("call it a day", "text me").
    static func contactName(_ raw: String) -> String? {
        var name = raw.trimmed
        if name.hasPrefix("my ") { name = String(name.dropFirst(3)) }
        let digits = name.filter(\.isNumber)
        if !digits.isEmpty {
            let allowed = CharacterSet(charactersIn: "+0123456789 -().")
            return name.unicodeScalars.allSatisfy(allowed.contains) && digits.count >= 3 ? name : nil
        }
        let words = name.split(separator: " ").map(String.init)
        guard (1...3).contains(words.count), !notNames.contains(name), let first = words.first, !notNames.contains(first),
              !sentenceRX.test(name) else { return nil }
        return name
    }
}
