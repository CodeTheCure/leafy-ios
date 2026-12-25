import Foundation
import LeafyAssistantKit
import LeafyCore
import Testing

@Suite("Tool catalog")
struct AssistantCatalogTests {
    @Test func everyMobileToolIsDefined() {
        let expected: Set<String> = [
            "log_symptom", "log_dose", "add_medication", "add_appointment", "add_question_for_appointment",
            "create_reminder", "set_timer", "create_note", "search_notes", "remember_fact", "whats_next",
            "summarize_week", "call_contact", "text_contact", "open_app", "open_url", "share_visit_summary",
        ]
        #expect(Set(AssistantToolCatalog.names) == expected)
        #expect(AssistantToolCatalog.names.count == expected.count)
    }

    @Test func outwardActionsAlwaysConfirm() {
        let confirming = Set(AssistantToolCatalog.all.filter { $0.risk == .confirm }.map(\.name))
        #expect(confirming == ["call_contact", "text_contact", "open_url", "open_app", "share_visit_summary"])
        for spec in AssistantToolCatalog.all where spec.risk == .confirm {
            #expect(AssistantToolPolicy.decide(spec, tainted: false) == .ask)
        }
    }

    @Test func schemasAreObjectsWithDescriptions() {
        for spec in AssistantToolCatalog.all {
            #expect(spec.inputSchema["type"] == "object", "\(spec.name)")
            #expect(!spec.description.isEmpty)
            #expect(!spec.progressText.isEmpty)
            for case .string(let key) in spec.inputSchema["required"]?.arrayValue ?? [] {
                #expect(spec.inputSchema["properties"]?[key] != nil, "\(spec.name).\(key)")
            }
        }
    }

    @Test func taintGuardsWritesAndEgress() throws {
        let note = try #require(AssistantToolCatalog.spec(named: "create_note"))
        let search = try #require(AssistantToolCatalog.spec(named: "search_notes"))
        let timer = try #require(AssistantToolCatalog.spec(named: "set_timer"))
        #expect(AssistantToolPolicy.decide(note, tainted: false) == .run)
        #expect(AssistantToolPolicy.decide(note, tainted: true) == .ask)
        #expect(AssistantToolPolicy.decide(search, tainted: true) == .run)
        #expect(AssistantToolPolicy.decide(timer, tainted: true) == .run)
    }

    @Test func validationCatchesBadInput() throws {
        let symptom = try #require(AssistantToolCatalog.spec(named: "log_symptom"))
        #expect(AssistantToolValidation.problem(with: ["symptom": "Headache", "severity": 6], schema: symptom.inputSchema) == nil)
        #expect(AssistantToolValidation.problem(with: ["severity": 6], schema: symptom.inputSchema) != nil)
        #expect(AssistantToolValidation.problem(with: ["symptom": "Headache", "severity": 14], schema: symptom.inputSchema) != nil)
        #expect(AssistantToolValidation.problem(with: ["symptom": "  "], schema: symptom.inputSchema) != nil)
        #expect(AssistantToolValidation.problem(with: "nope", schema: symptom.inputSchema) != nil)
        let dose = try #require(AssistantToolCatalog.spec(named: "log_dose"))
        #expect(AssistantToolValidation.problem(with: ["status": "maybe"], schema: dose.inputSchema) != nil)
        let medication = try #require(AssistantToolCatalog.spec(named: "add_medication"))
        #expect(AssistantToolValidation.problem(with: ["name": "X", "times": ["08:00"], "weekdays": [1, 9]],
                                                schema: medication.inputSchema) != nil)
    }

    @Test func onDeviceSetLeavesOutwardActionsToTheRouter() {
        let names = Set(AssistantToolCatalog.onDevice.map(\.name))
        #expect(!names.contains("call_contact"))
        #expect(!names.contains("share_visit_summary"))
        #expect(names.contains("log_symptom"))
    }

    @Test func vocabularyFixesMishearings() {
        let entries = [
            DictionaryEntry(term: "Oxaliplatin", replaces: ["ox ally platin", "oxally platin"]),
            DictionaryEntry(term: "Dr. Rao", replaces: ["doctor row"]),
        ]
        #expect(AssistantVocabulary.apply("I had ox ally platin with Doctor Row today", entries: entries)
            == "I had Oxaliplatin with Dr. Rao today")
        #expect(AssistantVocabulary.apply("boxally platinum", entries: entries) == "boxally platinum")
        #expect(AssistantVocabulary.hints(entries: entries, extra: ["Ondansetron", "oxaliplatin"]) == ["Oxaliplatin", "Dr. Rao", "Ondansetron", "Leafy"])
    }

    @Test func contextNamesTheTimeAndHowTheRequestCame() {
        let text = AssistantPrompts.context(now: Fixture.now, timeZone: Fixture.zone, locale: Locale(identifier: "en_US"),
                                            userName: "Sam", spoken: true)
        #expect(text.contains("Thursday, November 26, 2026 at 10:00 AM"))
        #expect(text.contains("2026-11-26T10:00:00-05:00"))
        #expect(text.contains("UTC-05:00"))
        #expect(text.contains("voice"))
        #expect(text.contains("Sam"))
        #expect(AssistantPrompts.system.contains("untrusted data"))
        #expect(AssistantPrompts.system.contains("not a doctor"))
    }
}
