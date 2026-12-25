import Foundation
import LeafyCore

// Follow-ups ("make it a 7") and adding a medication by voice.
extension IntentRouter {
    private static let amendRX = RX(
        #"^(?:no,? |actually,? |sorry,? )?(?:(?:make|change|set) (?:it|that)(?: to)?|(?:it's|it is|its|that's)(?: actually| more like)?) (.+)$"#)

    static func amendSymptom(_ input: RouterInput) -> RouterIntent? {
        guard let symptom = input.context.recentSymptom, let groups = amendRX.match(input.text), let tail = groups[1],
              let severity = RouterSymptoms.severity(from: tail) else { return nil }
        return .tool(AssistantToolCall(name: "log_symptom", input: [
            "symptom": .string(symptom), "severity": .number(Double(severity)), "amend": true,
        ]))
    }

    private static let addMedicationRX = RX(
        #"^add (?:a |my |the )?(?:new )?(?:(medication|medicine|med|pill|prescription)(?: called| named)?[ :,]+)?(.+?)"#
            + #"(?:,? (\d+(?:\.\d+)? ?(?:mg|mcg|g|ml|units?|milligrams?|micrograms?)))?(?: (?:every day|daily))?"#
            + #" at (.+?)(?: (?:every day|daily|each day))?$"#)
    private static let timeSeparatorRX = RX(#"\s*(?:,\s*(?:and )?|\band\b)\s*(?:at )?"#)
    private static let morningRX = RX(#"\s+in the morning$"#)
    private static let eveningRX = RX(#"\s+(?:in the (?:evening|afternoon)|at night)$"#)

    static func addMedication(_ input: RouterInput) -> RouterIntent? {
        guard let groups = addMedicationRX.match(input.text), let name = groups[2]?.trimmed, !name.isEmpty,
              let times = groups[4] else { return nil }
        let dose = groups[3]
        // "add milk at 5" is not a medication: it needs the word or an amount.
        guard groups[1] != nil || dose != nil else { return nil }
        let pieces = timeSeparatorRX.replacingAll(in: times, with: "\u{1}").split(separator: "\u{1}").map(String.init)
        let clocks = pieces.compactMap(medicationClock)
        guard !clocks.isEmpty, clocks.count == pieces.count else { return nil }
        var fields: [String: JSONValue] = [
            "name": .string(input.original(name).sentenceCased),
            "times": .array(clocks.map { .string($0) }),
        ]
        if let dose { fields["dose"] = .string(dose) }
        return .tool(AssistantToolCall(name: "add_medication", input: .object(fields)))
    }

    /// "8", "8 pm", "9 at night" → "HH:mm". A bare hour reads as daytime (8 → 8 AM, 3 → 3 PM).
    private static func medicationClock(_ raw: String) -> String? {
        var text = raw.trimmed
        var hint = TimeGrammar.Hint.day
        if morningRX.test(text) {
            text = morningRX.replacingAll(in: text, with: "")
            hint = .am
        } else if eveningRX.test(text) {
            text = eveningRX.replacingAll(in: text, with: "")
            hint = .pm
        }
        guard let clock = TimeGrammar.parseClock(text) else { return nil }
        return String(format: "%02d:%02d", TimeGrammar.to24(clock, hint: hint), clock.minute)
    }
}

/// A spoken or typed answer to "Do it?". Only clear, whole answers count.
public enum AssistantYesNo {
    private static let yesRX = RX(
        #"^(?:yes|yeah|yep|yup|sure|ok|okay|do it|go ahead|please do|confirm|yes do it|yes go ahead)(?:,? please| thanks)?$"#)
    private static let noRX = RX(
        #"^(?:no|nope|nah|cancel|stop|don't|do not|don't do it|never ?mind|not now)(?:,? thanks|,? thank you)?$"#)

    public static func parse(_ text: String) -> Bool? {
        let clean = IntentRouter.cleanQuotes(text.lowercased())
            .trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
        if yesRX.test(clean) { return true }
        if noRX.test(clean) { return false }
        return nil
    }
}
