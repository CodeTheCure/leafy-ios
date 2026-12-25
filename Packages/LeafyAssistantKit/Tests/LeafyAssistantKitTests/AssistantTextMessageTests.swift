import Foundation
import LeafyCore
import Testing
@testable import LeafyAssistantKit

/// Who a text goes to has to be exactly who the person named, numbers included.
@Suite("Text messages")
struct AssistantTextMessageTests {
    struct Case: Sendable { let said: String, name: String, message: String }

    static let cases = [
        Case(said: "text 555 0100 I'm running late", name: "555 0100", message: "I'm running late"),
        Case(said: "text 555 0100 10 minutes late", name: "555 0100", message: "10 minutes late"),
        Case(said: "text 555-0100 on my way", name: "555-0100", message: "On my way"),
        Case(said: "text 555 555 0100 I'm outside", name: "555 555 0100", message: "I'm outside"),
        Case(said: "text (555) 555-0100 2 more stops", name: "(555) 555-0100", message: "2 more stops"),
        Case(said: "text 1 555 555 0100 hello", name: "1 555 555 0100", message: "Hello"),
        Case(said: "message +1 555 555 0100 5 more minutes", name: "+1 555 555 0100", message: "5 more minutes"),
        Case(said: "text +44 7700 900123 hello", name: "+44 7700 900123", message: "Hello"),
        Case(said: "text 020 7946 0958 hello", name: "020 7946 0958", message: "Hello"),
        Case(said: "text 741741 home", name: "741741", message: "Home"),
        Case(said: "text 988 I need to talk", name: "988", message: "I need to talk"),
        Case(said: "text my mom I'm late", name: "mom", message: "I'm late"),
        Case(said: "text Maya I'm late, sorry", name: "Maya", message: "I'm late, sorry"),
        Case(said: "text Maya, I'm late", name: "Maya", message: "I'm late"),
        Case(said: "text Will see you soon", name: "Will", message: "See you soon"),
        // The message starts with a number of its own.
        Case(said: "text 020 7946 0958 5 minutes late", name: "020 7946 0958", message: "5 minutes late"),
        Case(said: "text 1-555-555-0100 2 more stops", name: "1-555-555-0100", message: "2 more stops"),
        Case(said: "text 9123 4567 hello", name: "9123 4567", message: "Hello"),
        // Every word of the message is kept.
        Case(said: "text mom I love you, thank you", name: "mom", message: "I love you, thank you"),
        Case(said: "text Maya thank you", name: "Maya", message: "Thank you"),
        Case(said: "text Maya call me right now", name: "Maya", message: "Call me right now"),
        Case(said: "text Maya I'm leaving now.", name: "Maya", message: "I'm leaving now."),
        Case(said: "text Maya where are you?", name: "Maya", message: "Where are you?"),
        Case(said: "Can you text Maya I'm late?", name: "Maya", message: "I'm late"),
        Case(said: "text Maya look at youtube dot com now", name: "Maya", message: "Look at youtube.com now"),
        Case(said: "text Maya that works", name: "Maya", message: "That works"),
        Case(said: "text 555 0100 that works", name: "555 0100", message: "That works"),
        Case(said: "text Maya that I'm on my way", name: "Maya", message: "I'm on my way"),
        Case(said: "text mom love you, see you soon", name: "mom", message: "Love you, see you soon"),
        // Names of more than one word.
        Case(said: "text Dr. Rao I'm on my way", name: "Dr. Rao", message: "I'm on my way"),
        Case(said: "text Aunt Maya, I'm here", name: "Aunt Maya", message: "I'm here"),
        Case(said: "text Maya Smith, I'm here", name: "Maya Smith", message: "I'm here"),
        Case(said: "text Ana Lopez saying I'm here", name: "Ana Lopez", message: "I'm here"),
    ]

    @Test(arguments: cases)
    func goesToTheRightPersonWithTheWholeMessage(_ item: Case) throws {
        let intent = IntentRouter.route(item.said, context: Fixture.context)
        guard case .tool(let call)? = intent else {
            Issue.record("“\(item.said)” gave \(String(describing: intent))")
            return
        }
        #expect(call.name == "text_contact", "\(item.said)")
        #expect(call.input["name"]?.stringValue == item.name, "\(item.said)")
        #expect(call.input["message"]?.stringValue == item.message, "\(item.said)")
    }

    /// Leafy can't tell where the name or number ends, so the assistant gets the whole sentence instead.
    @Test(arguments: [
        "text +91 98765 43210 2 more stops", "text +44 7700 900123 5 minutes late", "text 9123 4567 10 minutes late",
        "text 555 555 I'm late", "text Zoe running late, sorry", "text Ana Lopez, I'm here",
        "text size is too small", "text messages are too small", "text is blurry", "phone battery is low", "ring is missing",
        "phone number for Dr. Rao", "text Maya please",
    ])
    func anUnclearRecipientIsNotGuessed(_ said: String) {
        #expect(IntentRouter.route(said, context: Fixture.context) == nil, "\(said)")
    }

    @Test(arguments: [
        ("take a note: tell Maya thank you", "create_note", "body", "Tell Maya thank you"),
        ("take a note: buy milk please", "create_note", "body", "Buy milk"),
        ("take a note buy milk, thanks", "create_note", "body", "Buy milk"),
        ("Take a note: buy milk. Thank you.", "create_note", "body", "Buy milk"),
        ("take a note: ask Sam to pick up my pills for me", "create_note", "body", "Ask Sam to pick up my pills for me"),
        ("take a note: buy milk, for me please", "create_note", "body", "Buy milk"),
        ("take a note: it hurts more now", "create_note", "body", "It hurts more now"),
        ("remind me to call mom at 5 thank you", "create_reminder", "text", "Call mom"),
        ("remind me at 5 to say thank you", "create_reminder", "text", "Say thank you"),
        ("remind me at 5 to call mom please", "create_reminder", "text", "Call mom"),
        ("can you remind me at 5 to call mom?", "create_reminder", "text", "Call mom"),
        ("remember that I owe Maya a thank you", "remember_fact", "value", "I owe Maya a thank you"),
    ])
    func notesAndRemindersKeepTheirLastWords(_ said: String, tool: String, field: String, expected: String) {
        guard case .tool(let call)? = IntentRouter.route(said, context: Fixture.context) else {
            Issue.record("“\(said)” did nothing")
            return
        }
        #expect(call.name == tool, "\(said)")
        #expect(call.input[field]?.stringValue == expected, "\(said)")
    }

    @Test(arguments: ["text 555 0100", "text my mom", "text 555 555 0100"])
    func aTextWithNoMessageIsNotSentAsOne(_ said: String) {
        if case .tool(let call)? = IntentRouter.route(said, context: Fixture.context) {
            #expect(call.name != "text_contact", "\(said)")
        }
    }
}
