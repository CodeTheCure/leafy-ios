import Foundation
import LeafyCore
import Testing

@Suite("Record codec — round-trip with unknown fields")
struct CoreRecordCodecTests {
    private func object(_ data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    @Test func decodesTheDesktopNoteVector() throws {
        let json = #"{"id":"0b8f4d2e-6a1c-4f3b-9e7d-5c2a1b0f9e8d","title":"Questions for Dr. Rao","body":"Ask about the tingling in my fingers after cycle 3.","pinned":false,"source":"voice","createdAt":"2026-11-26T15:00:00.000Z","updatedAt":"2026-11-26T15:00:00.000Z"}"#
        let note = try RecordCodec.decode(Note.self, from: Data(json.utf8))
        #expect(note.title == "Questions for Dr. Rao")
        #expect(note.source == .voice)
        #expect(LeafyDates.iso(note.createdAt) == "2026-11-26T15:00:00.000Z")
    }

    @Test func keepsUnknownTopLevelAndNestedFields() throws {
        let json = ##"{"id":"m1","name":"Ondansetron","dose":"8 mg","schedule":{"times":["08:00"],"days":"daily","futureFlag":true},"instructions":"With food","active":true,"startedOn":null,"createdAt":"2026-11-01T08:00:00.000Z","updatedAt":"2026-11-01T08:00:00.000Z","color":"#8fd27a","tags":["nausea"]}"##
        var med = try RecordCodec.decode(Medication.self, from: Data(json.utf8))
        med.dose = "4 mg"
        let encoded = try RecordCodec.encode(med, preserving: Data(json.utf8))
        let result = object(encoded)
        #expect(result["dose"] as? String == "4 mg")
        #expect(result["color"] as? String == "#8fd27a")
        #expect((result["tags"] as? [String]) == ["nausea"])
        #expect((result["schedule"] as? [String: Any])?["futureFlag"] as? Bool == true)
        #expect(result["startedOn"] is NSNull)
        #expect(result["form"] == nil)
    }

    @Test func clearingAnOptionalRemovesTheOldValue() throws {
        var med = Medication(name: "Dex", dose: "4 mg", form: "tablet", schedule: MedicationSchedule(times: ["09:00"]))
        let first = try RecordCodec.encode(med, preserving: nil)
        #expect(object(first)["form"] as? String == "tablet")
        med.form = nil
        let second = try RecordCodec.encode(med, preserving: first)
        #expect(object(second)["form"] == nil)
    }

    @Test func nullableKeysAreWrittenAsNull() throws {
        let reminder = Reminder(text: "Water", dueAt: Date(timeIntervalSince1970: 1_800_000_000))
        let result = object(try RecordCodec.encode(reminder, preserving: nil))
        #expect(result["firedAt"] is NSNull)
        #expect(result["repeat"] as? String == "none")
        #expect(result["kind"] as? String == "reminder")
    }

    @Test func unknownEnumValuesSurvive() throws {
        let json = #"{"id":"f1","category":"insurance","label":"Plan","value":"Gold plan","source":"import","sourceRef":null,"pinned":true,"createdAt":"2026-11-01T08:00:00Z","updatedAt":"2026-11-01T08:00:00Z"}"#
        let fact = try RecordCodec.decode(Fact.self, from: Data(json.utf8))
        #expect(fact.category.rawValue == "insurance")
        #expect(fact.category.label == "Other")
        let result = object(try RecordCodec.encode(fact, preserving: Data(json.utf8)))
        #expect(result["category"] as? String == "insurance")
        #expect(result["source"] as? String == "import")
        #expect(result["sourceRef"] is NSNull)
    }

    @Test func scheduleDaysAcceptBothShapes() throws {
        let daily = try JSONDecoder().decode(ScheduleDays.self, from: Data(#""daily""#.utf8))
        #expect(daily == .daily)
        let weekly = try JSONDecoder().decode(ScheduleDays.self, from: Data("[5,1,3,1]".utf8))
        #expect(weekly == .weekdays([1, 3, 5]))
        #expect(weekly.includes(weekday: 3))
        #expect(!weekly.includes(weekday: 0))
        #expect(String(decoding: try JSONEncoder().encode(weekly), as: UTF8.self) == "[1,3,5]")
    }

    @Test func historyTimingsEncodeNulls() throws {
        let item = HistoryItem(raw: "log a headache", output: "Logged a headache.")
        let result = object(try RecordCodec.encode(item, preserving: nil))
        let timings = result["timings"] as? [String: Any]
        #expect(timings?["sttMs"] is NSNull)
        #expect(result["source"] as? String == "phone")
        #expect(result["app"] is NSNull)
        #expect(result["words"] as? Int == 3)
    }

    @Test func everyRecordTypeRoundTrips() throws {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        try roundTrip(Note(title: "T", body: "B", createdAt: now))
        try roundTrip(Fact(category: .careTeam, label: "Oncologist", value: "Dr. Rao", createdAt: now))
        try roundTrip(DictionaryEntry(term: "Oxaliplatin", replaces: ["ox ally platin"], createdAt: now))
        try roundTrip(Reminder(kind: .timer, text: "Tea", dueAt: now, repeatRule: .daily, createdAt: now))
        try roundTrip(ChatSession(title: "Hi", createdAt: now, messages: [ChatMessage(role: .user, content: "Hi", createdAt: now,
                                                                                       citations: [Citation(kind: .note, id: "n", title: "N", snippet: "s")])]))
        try roundTrip(LeafyDocument(name: "Plan", kind: .text, text: "Rest", createdAt: now))
        try roundTrip(Medication(name: "A", dose: "1", schedule: MedicationSchedule(times: ["08:00"], days: .weekdays([1])), createdAt: now))
        try roundTrip(DoseLog(medicationId: "m", scheduledFor: now, takenAt: nil, status: .skipped, createdAt: now))
        try roundTrip(SymptomLog(symptom: "Nausea", severity: 4, occurredAt: now, createdAt: now))
        try roundTrip(Appointment(title: "Infusion", startsAt: now, questions: ["Q1"], createdAt: now))
        try roundTrip(Profile(name: "Sam", updatedAt: now))
        try roundTrip(SecretRecord(providerId: "anthropic", value: "test-value"))
        try roundTrip(HistoryItem(createdAt: now, raw: "hello there", output: "hi"))
    }

    private func roundTrip<T: LeafyRecord>(_ value: T) throws {
        let data = try RecordCodec.encode(value, preserving: nil)
        let decoded = try RecordCodec.decode(T.self, from: data)
        #expect(decoded == value)
        let again = try RecordCodec.encode(decoded, preserving: data)
        #expect(object(again).count == object(data).count)
    }

    @Test func severityWordsAndClamp() {
        #expect(Severity.word(for: 0) == "None")
        #expect(Severity.word(for: 2) == "Mild")
        #expect(Severity.word(for: 5) == "Moderate")
        #expect(Severity.word(for: 8) == "Severe")
        #expect(Severity.word(for: 10) == "Worst possible")
        #expect(SymptomLog(symptom: "x", severity: 14).severity == 10)
        #expect(SymptomLog(symptom: "x", severity: -2).severity == 0)
    }

    @Test func idsMatchTheServerPattern() {
        #expect(LeafyIds.isValid(LeafyIds.make()))
        #expect(LeafyIds.isValid("secret:anthropic"))
        #expect(!LeafyIds.isValid("has space"))
        #expect(!LeafyIds.isValid(String(repeating: "a", count: 65)))
    }

    @Test func isoDatesParseBothForms() {
        #expect(LeafyDates.parse("2026-11-26T15:00:00Z") != nil)
        #expect(LeafyDates.parse("2026-11-26T15:00:00.123Z") != nil)
        #expect(LeafyDates.parse("2026-11-26T15:00:00+05:30") != nil)
        #expect(LeafyDates.parse("yesterday") == nil)
    }
}
