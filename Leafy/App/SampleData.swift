import Foundation
import LeafyCore

/// Demo content for previews, UI tests and screenshots (launch argument `-leafySampleData`).
/// Never added in normal use. Names and details are invented.
@MainActor
enum SampleData {
    /// Fixed id of the sample conversation (used by `-leafyOpenSampleChat`).
    static let sampleChatId = "sample-chat"

    static func seedIfEmpty(_ store: LeafyStore, now: Date = Date(), calendar: Calendar = .current) {
        guard store.medications.isEmpty, store.notes.isEmpty, store.symptomLogs.isEmpty else { return }
        seed(store, now: now, calendar: calendar)
    }

    static func seed(_ store: LeafyStore, now: Date = Date(), calendar: Calendar = .current) {
        func day(_ offset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            let base = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) ?? now
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base
        }

        if store.profile == nil { store.setName("Sam") }

        let ondansetron = Medication(name: "Ondansetron", dose: "8 mg", form: "tablet",
                                     schedule: MedicationSchedule(times: ["08:00", "20:00"]),
                                     instructions: "For nausea. Take with water.", startedOn: LeafyDates.day(day(-30, 9)),
                                     createdAt: day(-30, 9), refillNote: "Refill on the 12th")
        let dexamethasone = Medication(name: "Dexamethasone", dose: "4 mg", form: "tablet",
                                       schedule: MedicationSchedule(times: ["09:00"], days: .weekdays([1, 2, 3])),
                                       instructions: "With breakfast, the day before and after infusion.",
                                       createdAt: day(-30, 9))
        let vitaminD = Medication(name: "Vitamin D", dose: "1000 IU", form: "capsule",
                                  schedule: MedicationSchedule(times: ["12:30"]), createdAt: day(-30, 9))
        store.saveAll([ondansetron, dexamethasone, vitaminD])

        var logs: [DoseLog] = []
        for offset in -6...0 {
            for med in [ondansetron, dexamethasone, vitaminD] {
                for time in DoseSchedule.times(for: med, on: day(offset, 12), calendar: calendar) where time < now {
                    // A realistic, imperfect week: a couple of doses not logged.
                    if offset == -3 && med.id == vitaminD.id { continue }
                    if offset == -1 && time == day(-1, 20) { continue }
                    logs.append(DoseLog(medicationId: med.id, scheduledFor: time, takenAt: time.addingTimeInterval(7 * 60),
                                        createdAt: time.addingTimeInterval(7 * 60)))
                }
            }
        }
        store.saveAll(logs)

        let symptoms: [(Int, Int, String, Int, String)] = [
            (-13, 10, "Fatigue", 6, "Needed a nap after lunch."), (-12, 9, "Nausea", 5, ""),
            (-11, 18, "Fatigue", 7, ""), (-10, 8, "Tingling in fingers", 3, "Worse with cold drinks."),
            (-9, 14, "Fatigue", 5, ""), (-8, 9, "Nausea", 3, ""), (-7, 20, "Headache", 4, ""),
            (-6, 11, "Fatigue", 4, "Short walk helped."), (-5, 9, "Tingling in fingers", 4, ""),
            (-4, 16, "Fatigue", 3, ""), (-3, 10, "Nausea", 2, ""), (-2, 13, "Fatigue", 4, ""),
            (-1, 19, "Headache", 5, "After a long day."), (0, 9, "Fatigue", 3, ""),
        ]
        store.saveAll(symptoms.map { offset, hour, name, severity, notes in
            SymptomLog(symptom: name, severity: severity, notes: notes, occurredAt: day(offset, hour),
                       source: offset.isMultiple(of: 2) ? .voice : .manual, createdAt: day(offset, hour))
        })

        store.saveAll([
            Appointment(title: "Oncology follow-up", provider: "Dr. Rao", location: "City Cancer Center, 3rd floor",
                        startsAt: day(2, 10, 30), endsAt: day(2, 11, 15),
                        questions: ["Is the tingling in my fingers expected?", "Can I take my walk on infusion days?"],
                        createdAt: day(-5, 12)),
            Appointment(title: "Infusion, cycle 5", provider: "Infusion team", location: "City Cancer Center",
                        startsAt: day(6, 9), endsAt: day(6, 13), questions: [], createdAt: day(-5, 12)),
        ])

        store.saveAll([
            Note(title: "Questions for Dr. Rao", body: "Ask about the tingling in my fingers after cycle 3. Does it go away?",
                 pinned: true, source: .voice, createdAt: day(-4, 15)),
            Note(title: "Chemo days", body: "Bring the blue blanket and a water bottle. Infusion takes about four hours.",
                 source: .manual, createdAt: day(-9, 10)),
            Note(title: "Grocery list", body: "Ginger tea, crackers, soup, bananas.", source: .voice, createdAt: day(-1, 17)),
        ])

        store.saveAll([
            Fact(category: .careTeam, label: "Oncologist", value: "Dr. Rao at City Cancer Center.", source: .manual, createdAt: day(-20, 9)),
            Fact(category: .treatment, label: "Chemo cycle", value: "Every two weeks on Tuesdays.", source: .manual, createdAt: day(-20, 9)),
            Fact(category: .person, label: "Daughter", value: "Maya drives me to infusions.", source: .agent, createdAt: day(-15, 9)),
            Fact(category: .preference, label: "Morning walks", value: "A short walk in the morning helps my energy.", source: .chat, createdAt: day(-6, 9)),
        ])

        store.save(DictionaryEntry(term: "Oxaliplatin", replaces: ["ox ally platin", "oxally platin"],
                                   note: "Chemo drug", createdAt: day(-20, 9)))
        store.save(LeafyDocument(name: "After-treatment care sheet", kind: .text, text: """
            Common side effects during chemotherapy

            Tiredness: plan rest between activities. Short walks can help.

            Nausea: take anti-nausea medicine as prescribed. Eat small meals.

            Tingling in hands or feet: tell your care team. Avoid very cold drinks and surfaces for a few days after treatment.

            Call your care team straight away if you have a temperature of 38°C (100.4°F) or higher.

            (Sample document. Not medical advice.)
            """, createdAt: day(-12, 9)))
        let careSheet = store.documents.first { $0.name == "After-treatment care sheet" }
        let question = ChatMessage(role: .user, content: "What should I do about the tingling in my fingers?",
                                   createdAt: day(-1, 18))
        let answer = ChatMessage(
            role: .assistant,
            content: """
            Your care sheet says to tell your care team about tingling in your hands or feet, and to avoid very \
            cold drinks and surfaces for a few days after treatment. You also wrote a note to ask Dr. Rao whether \
            it goes away — a good question for your follow-up. I'm not a doctor, so check with your care team \
            before changing anything.
            """,
            createdAt: day(-1, 18).addingTimeInterval(20),
            citations: [
                Citation(kind: .document, id: careSheet?.id ?? "sample-doc", title: "After-treatment care sheet",
                         snippet: "Tingling in hands or feet: tell your care team. Avoid very cold drinks and surfaces…"),
                Citation(kind: .note, id: store.notes.first { $0.pinned }?.id ?? "sample-note", title: "Questions for Dr. Rao",
                         snippet: "Ask about the tingling in my fingers after cycle 3. Does it go away?"),
            ])
        store.save(ChatSession(id: sampleChatId, title: "Tingling in my fingers", createdAt: day(-1, 18),
                               updatedAt: day(-1, 18).addingTimeInterval(20), messages: [question, answer]))

        store.save(Reminder(text: "Drink a glass of water", dueAt: day(0, 15), createdAt: day(0, 8)))
        store.save(Reminder(text: "Call the pharmacy about the refill", dueAt: day(1, 10), createdAt: day(0, 8)))
    }
}
