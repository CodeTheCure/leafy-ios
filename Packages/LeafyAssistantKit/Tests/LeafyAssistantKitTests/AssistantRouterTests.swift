import Foundation
import LeafyAssistantKit
import LeafyCore
import Testing

/// One router expectation: the tool it should call and the input fields to check.
struct RouterToolCase: Sendable, CustomTestStringConvertible {
    let utterance: String
    let tool: String
    let fields: [String: JSONValue]
    /// Keys that must NOT be present.
    var absent: [String] = []

    var testDescription: String { utterance }
}

@Suite("Intent router")
struct AssistantRouterTests {
    static let toolCases: [RouterToolCase] = [
        // Symptoms
        RouterToolCase(utterance: "Hey Leafy, log a headache.", tool: "log_symptom", fields: ["symptom": "Headache"], absent: ["severity"]),
        RouterToolCase(utterance: "Hey, log a headache", tool: "log_symptom", fields: ["symptom": "Headache"], absent: ["severity"]),
        RouterToolCase(utterance: "I have a headache, it's a 6", tool: "log_symptom", fields: ["symptom": "Headache", "severity": 6]),
        RouterToolCase(utterance: "headache 7 out of 10", tool: "log_symptom", fields: ["symptom": "Headache", "severity": 7]),
        RouterToolCase(utterance: "My nausea is really bad", tool: "log_symptom", fields: ["symptom": "Nausea", "severity": 8]),
        RouterToolCase(utterance: "log fatigue mild", tool: "log_symptom", fields: ["symptom": "Fatigue", "severity": 3]),
        RouterToolCase(utterance: "I feel really dizzy", tool: "log_symptom", fields: ["symptom": "Dizziness", "severity": 7]),
        RouterToolCase(utterance: "log back pain 4", tool: "log_symptom", fields: ["symptom": "Back pain", "severity": 4]),
        RouterToolCase(utterance: "I'm feeling really tired today", tool: "log_symptom", fields: ["symptom": "Fatigue", "severity": 7]),
        RouterToolCase(utterance: "add a symptom: tingling in my toes", tool: "log_symptom", fields: ["symptom": "Tingling in my toes"]),
        RouterToolCase(utterance: "I've got a terrible migraine", tool: "log_symptom", fields: ["symptom": "Migraine", "severity": 8]),
        RouterToolCase(utterance: "nausea, about a five", tool: "log_symptom", fields: ["symptom": "Nausea", "severity": 5]),
        // Doses
        RouterToolCase(utterance: "I took my ondansetron", tool: "log_dose", fields: ["medicationId": "m1", "medication": "Ondansetron"], absent: ["status"]),
        RouterToolCase(utterance: "took my 8 o'clock pills", tool: "log_dose",
                       fields: ["scheduledFor": .string(LeafyDates.iso(Fixture.date(2026, 11, 26, 8, 0)))], absent: ["medication"]),
        RouterToolCase(utterance: "I took my morning meds", tool: "log_dose", fields: ["period": "morning"]),
        RouterToolCase(utterance: "I skipped my dexamethasone", tool: "log_dose", fields: ["medicationId": "m2", "status": "skipped"]),
        RouterToolCase(utterance: "I just took my pills", tool: "log_dose", fields: [:], absent: ["medication", "period", "scheduledFor"]),
        RouterToolCase(utterance: "I took my ondansetrone with breakfast", tool: "log_dose", fields: ["medicationId": "m1"]),
        RouterToolCase(utterance: "log my dexamethasone", tool: "log_dose", fields: ["medicationId": "m2"]),
        // What's next, week, visit summary, search
        RouterToolCase(utterance: "What's next?", tool: "whats_next", fields: ["about": "all"]),
        RouterToolCase(utterance: "when is my next dose", tool: "whats_next", fields: ["about": "doses"]),
        RouterToolCase(utterance: "what do I have today", tool: "whats_next", fields: ["about": "all"]),
        RouterToolCase(utterance: "do I have any appointments this week", tool: "whats_next", fields: ["about": "appointments"]),
        RouterToolCase(utterance: "How was my week?", tool: "summarize_week", fields: ["days": 7]),
        RouterToolCase(utterance: "share my visit summary", tool: "share_visit_summary", fields: [:]),
        RouterToolCase(utterance: "find my note about chemo schedule", tool: "search_notes", fields: ["query": "chemo schedule"]),
        RouterToolCase(utterance: "search my notes for insurance", tool: "search_notes", fields: ["query": "insurance"]),
        RouterToolCase(utterance: "what did I write about the port", tool: "search_notes", fields: ["query": "the port"]),
        // Memory and appointments
        RouterToolCase(utterance: "Remember that my oncologist is Dr. Rao", tool: "remember_fact", fields: ["label": "Oncologist", "value": "Dr. Rao"]),
        RouterToolCase(utterance: "add a question for my appointment: is it okay to exercise", tool: "add_question_for_appointment",
                       fields: ["question": "Is it okay to exercise?"], absent: ["appointment"]),
        RouterToolCase(utterance: "ask the doctor about the tingling in my hands", tool: "add_question_for_appointment",
                       fields: ["question": "The tingling in my hands"]),
        RouterToolCase(utterance: "remind me to ask my oncologist if I can travel", tool: "add_question_for_appointment",
                       fields: ["question": "If I can travel"]),
        RouterToolCase(utterance: "ask Dr. Rao about my scan results", tool: "add_question_for_appointment",
                       fields: ["question": "My scan results", "appointment": "Dr. Rao"]),
        RouterToolCase(utterance: "add an appointment with Dr. Rao tomorrow at 3", tool: "add_appointment",
                       fields: ["title": "Appointment with Dr. Rao", "provider": "Dr. Rao",
                                "startsAt": .string(LeafyDates.iso(Fixture.date(2026, 11, 27, 15, 0)))]),
        // Calls, texts, links, apps
        RouterToolCase(utterance: "Call Maya", tool: "call_contact", fields: ["name": "Maya"]),
        RouterToolCase(utterance: "call my mom", tool: "call_contact", fields: ["name": "mom"]),
        RouterToolCase(utterance: "Text Maya I'm running late", tool: "text_contact", fields: ["name": "Maya", "message": "I'm running late"]),
        RouterToolCase(utterance: "text Maya Smith I'm on my way", tool: "text_contact", fields: ["name": "Maya Smith", "message": "I'm on my way"]),
        RouterToolCase(utterance: "send a text to Mom saying I'll be home soon", tool: "text_contact",
                       fields: ["name": "Mom", "message": "I'll be home soon"]),
        RouterToolCase(utterance: "open youtube dot com", tool: "open_url", fields: ["url": "https://youtube.com"]),
        RouterToolCase(utterance: "open Spotify", tool: "open_app", fields: ["app": "spotify"]),
        RouterToolCase(utterance: "open the music app", tool: "open_app", fields: ["app": "music"]),
        RouterToolCase(utterance: "launch my chart", tool: "open_app", fields: ["app": "mychart"]),
        // Timers, reminders, notes
        RouterToolCase(utterance: "set a timer for 10 minutes", tool: "set_timer", fields: ["minutes": 10], absent: ["label"]),
        RouterToolCase(utterance: "start a 5 minute timer for tea", tool: "set_timer", fields: ["minutes": 5, "label": "Tea"]),
        RouterToolCase(utterance: "Remind me to call the pharmacy at 3", tool: "create_reminder",
                       fields: ["text": "Call the pharmacy", "dueAt": .string(LeafyDates.iso(Fixture.date(2026, 11, 26, 15, 0)))], absent: ["repeat"]),
        RouterToolCase(utterance: "remind me to take my pills every day at 8", tool: "create_reminder",
                       fields: ["text": "Take my pills", "repeat": "daily", "dueAt": .string(LeafyDates.iso(Fixture.date(2026, 11, 26, 20, 0)))]),
        RouterToolCase(utterance: "take a note: ask about the rash", tool: "create_note", fields: ["body": "Ask about the rash"]),
        RouterToolCase(utterance: "Could you please jot down that my port flush is on the 3rd", tool: "create_note",
                       fields: ["body": "My port flush is on the 3rd"]),
    ]

    @Test(arguments: toolCases)
    func routesToTools(_ testCase: RouterToolCase) throws {
        let intent = IntentRouter.route(testCase.utterance, context: Fixture.context)
        let call = try #require(intent?.toolCall, "no tool for \(testCase.utterance): \(String(describing: intent))")
        #expect(call.name == testCase.tool)
        for (key, value) in testCase.fields {
            #expect(call.input[key] == value, "\(key) was \(String(describing: call.input[key]))")
        }
        for key in testCase.absent {
            #expect(call.input[key] == nil, "\(key) should be absent")
        }
    }

    @Test(arguments: [
        ("what time is it", RouterIntent.answer(.time)),
        ("What's the date today?", .answer(.date)),
        ("what can you do", .answer(.help)),
        ("thank you", .answer(.thanks)),
        ("Hey Leafy", .answer(.greeting)),
        ("Hello there", .answer(.greeting)),
        ("open my journal", .openScreen(.journal)),
        ("show my medications", .openScreen(.medications)),
        ("go to settings", .openScreen(.settings)),
        ("show me my notes", .openScreen(.notes)),
        ("never mind", .dismiss),
        ("Cancel.", .dismiss),
    ])
    func routesToLocalIntents(utterance: String, expected: RouterIntent) {
        #expect(IntentRouter.route(utterance, context: Fixture.context) == expected)
    }

    @Test(arguments: [
        "I'm going to open up about my feelings",
        "I took my dog for a walk",
        "I have a meeting at 5",
        "call it a day",
        "my headache is gone",
        "tell me about chemotherapy side effects",
        "open the pod bay doors",
        "remind me to call mom",
        "I feel like going for a walk",
        "open http://example.com",
        "text me later",
        "what is the capital of France",
        "log my weight 150",
        "I'm confused about my schedule",
        "my daughter is visiting tomorrow at 3",
        "record a voice memo",
    ])
    func ordinarySentencesDoNothing(utterance: String) {
        #expect(IntentRouter.route(utterance, context: Fixture.context) == nil)
    }

    @Test(arguments: [
        ("Hey Leafy, set a timer for 10 minutes please.", "set a timer for 10 minutes"),
        ("Could you please open YouTube dot com?", "open youtube.com"),
        ("“Okay, Leafy, what’s next?”", "what's next"),
        ("um, so, log a headache, thanks", "log a headache"),
    ])
    func normalizes(raw: String, expected: String) {
        #expect(IntentRouter.normalizeUtterance(raw) == expected)
    }

    @Test func longUtterancesGoToTheAgent() {
        let long = "log a headache " + String(repeating: "and more words ", count: 30)
        #expect(IntentRouter.route(long, context: Fixture.context) == nil)
    }

    @Test(arguments: [
        ("ondansetron", "m1"), ("my Ondansetron", "m1"), ("ondansetrone", "m1"), ("dexamethazone", "m2"),
        ("vitamin d", "m3"), ("Vitamin", "m3"),
    ])
    func matchesMedications(spoken: String, id: String) {
        #expect(RouterMedicationMatcher.match(spoken, in: Fixture.medications)?.id == id)
    }

    @Test func ambiguousMedicationsDoNotMatch() {
        let meds = [RouterMedication(id: "a", name: "Vitamin D"), RouterMedication(id: "b", name: "Vitamin B12")]
        #expect(RouterMedicationMatcher.match("vitamin", in: meds) == nil)
        #expect(RouterMedicationMatcher.match("vitamin b12", in: meds)?.id == "b")
    }

    @Test(arguments: [("really bad", 8), ("a 6", 6), ("7 out of 10", 7), ("mild", 3), ("it's about a four", 4), ("the worst", 10)])
    func severityWords(phrase: String, expected: Int) {
        #expect(RouterSymptoms.severity(from: phrase) == expected)
    }

    @Test func knownAppsOnly() {
        #expect(AssistantKnownApps.resolve("the YouTube app")?.key == "youtube")
        #expect(AssistantKnownApps.resolve("banking") == nil)
        #expect(AssistantKnownApps.all.allSatisfy { !$0.url.hasPrefix("http") })
    }
}
