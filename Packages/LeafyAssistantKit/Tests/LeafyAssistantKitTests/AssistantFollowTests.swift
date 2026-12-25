import Foundation
import LeafyAssistantKit
import LeafyCore
import Testing

// Now is Thursday 2026-11-26 10:00 in New York.
@Suite("Dates, follow-ups and answers")
struct AssistantFollowTests {
    @Test(arguments: [
        ("call the clinic on December 30 at 9", "2026-12-30 09:00", "call the clinic"),
        ("on January 5th at 8 to get bloodwork", "2027-01-05 08:00", "get bloodwork"),
        ("on January 5th to get bloodwork at 8", "2027-01-05 08:00", "get bloodwork"),
        ("get labs the day after tomorrow at 9", "2026-11-28 09:00", "get labs"),
        ("call the nurse next Monday at 5", "2026-11-30 17:00", "call the nurse"),
        ("call the nurse at 9 on the 3rd of December", "2026-12-03 09:00", "call the nurse"),
        ("tomorrow to call mom at 5", "2026-11-27 17:00", "call mom"),
    ])
    func datedMoments(text: String, expected: String, rest: String) {
        let match = TimeGrammar.extractWhen(text, now: Fixture.now, calendar: Fixture.calendar)
        #expect(Fixture.local(match?.at) == expected)
        #expect(match?.rest.replacingOccurrences(of: "to ", with: "", options: .anchored) == rest)
    }

    @Test(arguments: [
        "refill next week at 5", "call the clinic next friday at 3", "call in 2 days at 9",
        "pay rent on the 5th at 2", "call on February 30 at 9", "call on November 1 at 9",
        "do labs sometime in December at 9", "book it after the weekend at 9",
    ])
    func unsureDatesAreNeverGuessed(text: String) {
        #expect(TimeGrammar.extractWhen(text, now: Fixture.now, calendar: Fixture.calendar) == nil, "\(text)")
    }

    private func route(_ text: String, recent: String? = nil) -> AssistantToolCall? {
        var context = RouterContext.with(medications: [], now: Fixture.now, calendar: Fixture.calendar)
        context.recentSymptom = recent
        return IntentRouter.route(text, context: context)?.toolCall
    }

    @Test func makeItASevenChangesTheLastSymptom() {
        for text in ["make it a 7", "actually it's a 7", "change that to 7 out of 10"] {
            let call = route(text, recent: "Headache")
            #expect(call?.name == "log_symptom", "\(text)")
            #expect(call?.input["severity"] == 7)
            #expect(call?.input["amend"] == true)
        }
        #expect(route("make it a 7") == nil)
    }

    @Test func addsAMedicationByVoice() {
        let call = route("add ondansetron 8 mg at 8am and 8pm")
        #expect(call?.name == "add_medication")
        #expect(call?.input["name"] == "Ondansetron")
        #expect(call?.input["dose"] == "8 mg")
        #expect(call?.input["times"] == ["08:00", "20:00"])
        #expect(route("add a medication called zinc at 9 at night")?.input["times"] == ["21:00"])
        #expect(route("add milk at 5")?.name != "add_medication")
        #expect(AssistantToolCatalog.onDevice.contains { $0.name == "add_medication" })
    }

    @Test func yesAndNoNeedAWholeAnswer() {
        #expect(AssistantYesNo.parse("Yes.") == true)
        #expect(AssistantYesNo.parse("go ahead") == true)
        #expect(AssistantYesNo.parse("No thanks") == false)
        #expect(AssistantYesNo.parse("yes but change the message") == nil)
        #expect(AssistantYesNo.parse("call Maya") == nil)
    }

    @Test func onDevicePromptCarriesRecentTurns() {
        let history: [AssistantMessage] = [.user("log a headache"), .assistant(AssistantReplyTurn(text: "Logged it."))]
        let prompt = AssistantPrompts.onDevicePrompt(history: history, userText: "make it a 7", contextText: "Now")
        #expect(prompt.contains("Person: log a headache\nLeafy: Logged it."))
        #expect(prompt.hasSuffix("The person said: make it a 7"))
    }
}
