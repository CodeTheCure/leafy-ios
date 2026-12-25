import Foundation
import Testing
@testable import LeafyCore

@Suite("Records the Mac and the phone can both read")
struct CoreSyncCompatibilityTests {
    private func json<T: LeafyRecord>(_ value: T) throws -> Data {
        try RecordCodec.encode(value, preserving: nil)
    }

    @Test func ordinaryRecordsFitTheMac() throws {
        #expect(MacLimits.accepts(try json(Note(title: "Ask", body: "Tingling")), in: .notes))
        #expect(MacLimits.accepts(try json(Reminder(text: "Water", dueAt: Date())), in: .reminders))
    }

    @Test func overLongTextDoesNotFit() throws {
        let long = String(repeating: "a", count: 201)
        #expect(!MacLimits.accepts(try json(Note(title: long, body: "")), in: .notes))
        #expect(!MacLimits.accepts(try json(Reminder(text: String(repeating: "a", count: 301), dueAt: Date())), in: .reminders))
        #expect(!MacLimits.accepts(try json(Fact(category: .goal, label: "Walk", value: String(repeating: "a", count: 2001))), in: .facts))
        #expect(!MacLimits.accepts(try json(Appointment(title: "Visit", startsAt: Date(), questions: [String(repeating: "a", count: 1001)])), in: .appointments))
    }

    @Test func lengthsAreCountedTheWayTheMacCountsThem() throws {
        // 101 emoji are 202 UTF-16 units, which is what JavaScript's length reports.
        #expect(!MacLimits.accepts(try json(Note(title: String(repeating: "🙂", count: 101), body: "")), in: .notes))
    }

    @Test func emptyRequiredTextAndTooManyItemsDoNotFit() throws {
        #expect(!MacLimits.accepts(try json(Reminder(text: "", dueAt: Date())), in: .reminders))
        let entry = DictionaryEntry(term: "Taxol", replaces: (0..<21).map { "t\($0)" })
        #expect(!MacLimits.accepts(try json(entry), in: .dictionary))
    }

    @Test func fractionalSeverityIsRounded() throws {
        let data = Data(#"{"id":"s1","symptom":"Nausea","severity":6.5,"notes":"","occurredAt":"2026-11-26T15:00:00.000Z","source":"manual","createdAt":"2026-11-26T15:00:00.000Z"}"#.utf8)
        #expect(try RecordCodec.decode(SymptomLog.self, from: data).severity == 7)
    }

    @Test func unknownFieldsInsideListsSurviveAnEdit() throws {
        var chat = ChatSession(id: "c1", messages: [ChatMessage(id: "m1", role: .user, content: "Hi")])
        var object = try #require(RecordCodec.object(from: try json(chat)))
        var messages = try #require(object["messages"] as? [[String: Any]])
        messages[0]["reaction"] = "heart"
        object["messages"] = messages
        let previous = try JSONSerialization.data(withJSONObject: object)

        chat.messages.append(ChatMessage(id: "m2", role: .assistant, content: "Hello"))
        let merged = try RecordCodec.encode(chat, preserving: previous)

        let result = try #require(RecordCodec.object(from: merged)?["messages"] as? [[String: Any]])
        #expect(result.count == 2)
        #expect(result[0]["reaction"] as? String == "heart")
        #expect(result[1]["reaction"] == nil)
    }

    @Test func clearingEveryHoursRemovesIt() throws {
        var reminder = Reminder(text: "Meds", dueAt: Date(), repeatRule: .hours, everyHours: 8)
        let previous = try json(reminder)
        reminder.repeatRule = .daily
        reminder.everyHours = nil
        let next = try RecordCodec.encode(reminder, preserving: previous)
        #expect(RecordCodec.object(from: next)?["everyHours"] == nil)
    }
}
