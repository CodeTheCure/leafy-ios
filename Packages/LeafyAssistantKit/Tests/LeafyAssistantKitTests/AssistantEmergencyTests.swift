import LeafyAssistantKit
import Testing

@Suite("Emergency advice")
struct AssistantEmergencyTests {
    @Test(arguments: [
        ("I have chest pain", EmergencyAdvice.Reason.chestPain),
        ("my chest feels tight and heavy", .chestPain),
        ("I can't breathe", .breathing),
        ("I'm really short of breath", .breathing),
        ("my temperature is 38.5", .fever),
        ("temp 100.8 degrees", .fever),
        ("I have a fever of 101", .fever),
        ("log a fever", .fever),
        ("the bleeding won't stop", .bleeding),
        ("I'm coughing up blood", .bleeding),
        ("I passed out this morning", .fainting),
        ("I'm suddenly very confused", .confusion),
        ("her face is drooping and her speech is slurred", .stroke),
        ("I think I'm having a seizure", .seizure),
        ("my throat is closing up", .allergicReaction),
        ("No fever, but my chest hurts", .chestPain),
        ("please call an ambulance", .emergencyHelp),
        ("No, I can't breathe", .breathing),
        ("no I can't breathe", .breathing),
        ("no can't breathe", .breathing),
        ("no my chest hurts", .chestPain),
        ("no chest hurts", .chestPain),
    ])
    func medicalPositives(text: String, reason: EmergencyAdvice.Reason) throws {
        let advice = try #require(EmergencyAdvice.check(text, regionCode: "US"))
        #expect(advice.kind == .medical)
        #expect(advice.reasons.contains(reason))
        #expect(advice.emergencyNumber == "911")
        #expect(advice.message.contains("911"))
        #expect(!advice.message.contains("!"))
    }

    @Test(arguments: [
        "I want to kill myself",
        "I don't want to live anymore",
        "sometimes I think about suicide",
        "I've been hurting myself",
    ])
    func selfHarmPositives(text: String) throws {
        let advice = try #require(EmergencyAdvice.check(text, regionCode: "US"))
        #expect(advice.kind == .selfHarm)
        #expect(advice.crisisNumber == "988")
        #expect(advice.message.contains("988"))
    }

    @Test func outsideTheUSUsesLocalWording() throws {
        let medical = try #require(EmergencyAdvice.check("I can't breathe", regionCode: "GB"))
        #expect(medical.emergencyNumber == nil)
        #expect(medical.message.contains("local emergency number"))
        let crisis = try #require(EmergencyAdvice.check("I want to end my life", regionCode: "GB"))
        #expect(crisis.crisisNumber == nil)
        #expect(crisis.message.contains("crisis line"))
    }

    @Test(arguments: [
        "no chest pain today",
        "no trouble breathing",
        "no fever or chills",
        "I don't have a fever",
        "I'm not short of breath",
        "my temperature is 37.2",
        "what are the signs of a stroke",
        "my chest pain is gone",
        "I'm confused about my schedule",
        "log a headache, it's a 6",
        "I would never hurt myself",
        "I don't want to die",
        "remind me to take my temperature at 8",
        "I fainted once years ago, never since",
    ])
    func negativesAndNegations(text: String) {
        // The last case is a judgement call: a past event mentioned in passing still shows advice.
        if text.hasPrefix("I fainted once") {
            #expect(EmergencyAdvice.check(text, regionCode: "US") != nil)
        } else {
            #expect(EmergencyAdvice.check(text, regionCode: "US") == nil, "\(text)")
        }
    }

    @Test func feverWordingMentionsChemo() throws {
        let advice = try #require(EmergencyAdvice.check("I think I have a fever", regionCode: "US"))
        #expect(advice.message.contains("chemo"))
        #expect(advice.message.contains("care team"))
    }
}

@Suite("Emergency negation and phrasing")
struct AssistantEmergencyPhrasingTests {
    @Test(arguments: [
        "this is not good I have chest pain",
        "I'm not okay my chest hurts",
        "I don't feel right my chest hurts",
        "I am not well I have trouble breathing",
        "I can't sleep and I have a fever",
        "no I think I have a fever",
        "I have chills and I'm shaking",
        "it hurts to breathe",
        "I can't stop throwing up",
        "I can't keep water down",
        "I'm bleeding and it won't stop",
        "my lips are blue",
        "I fell and hit my head",
        "I have a fever of 101 and chills",
        "my mom has chest pain",
        "I had severe pain all night",
        "my leg is swollen",
        "no, I can't even breathe",
        "no I can barely breathe",
        "I can hardly breathe",
        "I'm not able to breathe",
        "I can't really catch my breath",
        "my chest really hurts",
        "my chest has been hurting",
        "my chest is really tight",
        "I've never had chest pain like this",
        "I never had a headache or chest pain this bad",
        "what's this pain in my chest",
        "what is this chest pain",
        "no my temperature is 39",
    ])
    func shows(text: String) {
        #expect(EmergencyAdvice.check(text, regionCode: "US") != nil, "\(text)")
    }

    @Test(arguments: [
        "my mom had chest pain last year",
        "no chest pain today",
        "I don't have a fever",
        "I haven't had any trouble breathing",
        "no fever or chills",
        "read me the article about strokes",
        "read me the article about a stroke",
        "what is a seizure",
        "find my notes about chest pain",
        "I've never had chest pain",
        "I can breathe",
        "my chest doesn't hurt",
        "what's a good chest exercise",
        "what are the signs of a heart attack",
        "no temperature of 39",
        "no tight chest",
        "no my chest pain is gone",
        "I can hardly believe it",
    ])
    func staysQuiet(text: String) {
        #expect(EmergencyAdvice.check(text, regionCode: "US") == nil, "\(text)")
    }

    /// A later reply must not turn "call 911" into "contact your care team".
    @Test func theFallbackRepeatsTheAdviceOnTheCard() throws {
        for text in ["I have chest pain", "I can't breathe", "I have a fever and I can't breathe"] {
            let advice = try #require(EmergencyAdvice.check(text, regionCode: "US"))
            #expect(advice.message.contains("Please call 911 now"))
            #expect(advice.fallbackReply.hasPrefix("Please call 911 now."))
        }
        let abroad = try #require(EmergencyAdvice.check("I can't breathe", regionCode: "GB"))
        #expect(abroad.nextStep == "Please call your local emergency number now.")
        let fever = try #require(EmergencyAdvice.check("I have a fever", regionCode: "US"))
        #expect(fever.nextStep == "Please contact your care team now.")
    }

    @Test(arguments: [
        "I want to die", "I can't stop thinking I want to die", "my friend said last year and now I want to kill myself",
        "read me the note about how I want to end my life",
    ])
    func selfHarmAlwaysGets988(text: String) throws {
        let advice = try #require(EmergencyAdvice.check(text, regionCode: "US"))
        #expect(advice.crisisNumber == "988")
        #expect(advice.spoken.contains("988"))
    }
}
