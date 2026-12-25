import CoreGraphics
import Foundation
@testable import Leafy
import LeafyCore
import Testing

/// Fixed moments in the test's local calendar.
private enum JournalTestClock {
    static let calendar = Calendar.current

    /// Thursday 26 November 2026, 14:00 local.
    static let now: Date = date(2026, 11, 26, 14, 0)

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    static func at(dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        let day = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: now))!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }
}

@Suite("Journal — visit summary from sample data")
@MainActor
struct JournalVisitSummaryTests {
    private func seededStore() -> LeafyStore {
        let store = LeafyStore(inMemory: true)
        SampleData.seed(store, now: JournalTestClock.now)
        return store
    }

    @Test func symptomCountsAveragesAndHighest() throws {
        let summary = VisitSummaryBuilder.summary(store: seededStore(), now: JournalTestClock.now)
        #expect(summary.name == "Sam")
        #expect(summary.symptoms.map(\.name) == ["Fatigue", "Nausea", "Headache", "Tingling in fingers"])

        let fatigue = try #require(summary.symptoms.first { $0.name == "Fatigue" })
        #expect(fatigue.count == 7)
        #expect(abs(fatigue.average - 32.0 / 7.0) < 0.0001)
        #expect(fatigue.highest == 7)
        #expect(fatigue.notes.map(\.text).contains("Needed a nap after lunch."))
        #expect(fatigue.notes.map(\.text).contains("Short walk helped."))

        let nausea = try #require(summary.symptoms.first { $0.name == "Nausea" })
        #expect(nausea.count == 3)
        #expect(abs(nausea.average - 10.0 / 3.0) < 0.0001)
        #expect(nausea.highest == 5)

        let headache = try #require(summary.symptoms.first { $0.name == "Headache" })
        #expect(headache.count == 2)
        #expect(headache.average == 4.5)
    }

    @Test func medicationAdherenceOverTwoWeeks() throws {
        let summary = VisitSummaryBuilder.summary(store: seededStore(), now: JournalTestClock.now)
        // Ondansetron 08:00 + 20:00 daily. Logs exist for the last 7 days only, minus yesterday 20:00;
        // today 20:00 is still upcoming and isn't counted.
        let ondansetron = try #require(summary.medications.first { $0.name.hasPrefix("Ondansetron") })
        #expect(ondansetron.taken == 12)
        #expect(ondansetron.notLogged == 15)
        #expect(ondansetron.skipped == 0)
        #expect(ondansetron.counted == 27)
        #expect(ondansetron.percent == 44)
        #expect(ondansetron.refillNote == "Refill on the 12th")
        #expect(ondansetron.schedule.hasPrefix("Every day at "))

        // Vitamin D 12:30 daily, one day in the last week not logged; today's 12:30 is logged.
        let vitaminD = try #require(summary.medications.first { $0.name.hasPrefix("Vitamin D") })
        #expect(vitaminD.taken == 6)
        #expect(vitaminD.notLogged == 8)
        #expect(vitaminD.percent == 43)
    }

    @Test func questionsComeFromTheNextAppointment() throws {
        let store = seededStore()
        let summary = VisitSummaryBuilder.summary(store: store, now: JournalTestClock.now)
        let next = try #require(summary.nextAppointment)
        #expect(next.title == "Oncology follow-up")
        #expect(next.questions == ["Is the tingling in my fingers expected?", "Can I take my walk on infusion days?"])

        let infusion = try #require(store.appointments.first { $0.title.hasPrefix("Infusion") })
        let focused = VisitSummaryBuilder.summary(store: store, now: JournalTestClock.now, focus: infusion)
        #expect(focused.nextAppointment?.title == "Infusion, cycle 5")
        #expect(focused.nextAppointment?.questions.isEmpty == true)
    }

    @Test func plainTextHasEverySection() {
        let text = VisitSummaryBuilder.text(store: seededStore(), now: JournalTestClock.now)
        #expect(text.hasPrefix("Visit summary for Sam\n"))
        #expect(text.contains("(last 14 days)"))
        #expect(text.contains("- Fatigue: Logged 7 times. Average 4.6 of 10, highest 7 (Severe)."))
        #expect(text.contains("- Nausea: Logged 3 times. Average 3.3 of 10, highest 5 (Moderate)."))
        #expect(text.contains("Taken 12 of 27 scheduled doses (44%). 15 not logged."))
        #expect(text.contains("Questions for Oncology follow-up"))
        #expect(text.contains("1. Is the tingling in my fingers expected?"))
        #expect(text.contains("2. Can I take my walk on infusion days?"))
        #expect(text.hasSuffix(VisitSummary.footer))
    }

    @Test func emptyStoreSaysSoPlainly() {
        let store = LeafyStore(inMemory: true)
        let text = VisitSummaryBuilder.text(store: store, now: JournalTestClock.now)
        #expect(text.hasPrefix("Visit summary\n"))
        #expect(text.contains("No symptoms logged in these two weeks."))
        #expect(text.contains("No medications added."))
        #expect(text.contains("No upcoming appointment."))
    }

    @Test func recentVisitNotesAreIncluded() {
        let store = LeafyStore(inMemory: true)
        store.save(Appointment(title: "Check-in", provider: "Nurse Lee", startsAt: JournalTestClock.at(dayOffset: -3, 10),
                               notes: "Blood counts look okay. Keep drinking water."))
        store.save(Appointment(title: "Old visit", startsAt: JournalTestClock.at(dayOffset: -40, 10), notes: "Too old"))
        let summary = VisitSummaryBuilder.summary(store: store, now: JournalTestClock.now)
        #expect(summary.visitNotes.map(\.title) == ["Check-in"])
        #expect(summary.plainText.contains("Notes from recent visits"))
        #expect(summary.plainText.contains("Check-in: Blood counts look okay."))
    }

    @Test func pdfIsWrittenAndBreaksPages() throws {
        let store = seededStore()
        let url = try VisitSummaryBuilder.makePDF(store: store, now: JournalTestClock.now)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(url.pathExtension == "pdf")
        let data = try Data(contentsOf: url)
        #expect(data.prefix(4) == Data("%PDF".utf8))
        let document = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        #expect(document.numberOfPages >= 1)

        // Lots of symptoms with notes must flow onto more pages.
        var long = VisitSummaryBuilder.summary(store: store, now: JournalTestClock.now)
        long.symptoms = (1...60).map { index in
            VisitSummary.SymptomLine(name: "Symptom \(index)", count: index, average: 4.2, highest: 6,
                                     notes: [VisitSummary.NoteLine(date: JournalTestClock.now, text: "A note that is long enough to wrap onto a second line of the page.")])
        }
        let longDocument = try #require(CGPDFDocument(CGDataProvider(data: VisitSummaryPDF.render(long) as CFData)!))
        #expect(longDocument.numberOfPages > 2)
    }
}

@Suite("Journal — symptom trends and safety")
struct JournalSymptomTests {
    @Test func trendKeepsTheHighestEachDayPerSymptom() {
        let logs = [
            SymptomLog(symptom: "Fatigue", severity: 3, occurredAt: JournalTestClock.at(dayOffset: 0, 9)),
            SymptomLog(symptom: "fatigue ", severity: 7, occurredAt: JournalTestClock.at(dayOffset: 0, 13)),
            SymptomLog(symptom: "Nausea", severity: 4, occurredAt: JournalTestClock.at(dayOffset: -1, 10)),
            SymptomLog(symptom: "Fatigue", severity: 5, occurredAt: JournalTestClock.at(dayOffset: -2, 10)),
            SymptomLog(symptom: "Fatigue", severity: 9, occurredAt: JournalTestClock.at(dayOffset: -20, 10)),
        ]
        let points = SymptomInsights.trend(logs: logs, days: 14, now: JournalTestClock.now)
        #expect(points.count == 3)
        #expect(points.map(\.severity) == [5, 4, 7])
        #expect(points.last?.count == 2)
        #expect(points.last?.day == Calendar.current.startOfDay(for: JournalTestClock.now))
        #expect(Set(points.map(\.symptom)) == ["Fatigue", "Nausea"])

        let month = SymptomInsights.trend(logs: logs, days: 30, now: JournalTestClock.now)
        #expect(month.count == 4)
    }

    @Test func groupsByDayNewestFirst() {
        let logs = [
            SymptomLog(symptom: "Pain", severity: 2, occurredAt: JournalTestClock.at(dayOffset: -1, 8)),
            SymptomLog(symptom: "Pain", severity: 4, occurredAt: JournalTestClock.at(dayOffset: 0, 8)),
            SymptomLog(symptom: "Fever", severity: 6, occurredAt: JournalTestClock.at(dayOffset: 0, 12)),
        ]
        let days = SymptomInsights.days(logs)
        #expect(days.count == 2)
        #expect(days.first?.logs.map(\.symptom) == ["Fever", "Pain"])
    }

    @Test func careTeamNudgeForUrgentSymptomsOrHighSeverity() {
        #expect(SymptomSafety.shouldNudge(symptom: "Fever", severity: 2))
        #expect(SymptomSafety.shouldNudge(symptom: "Shortness of breath", severity: 3))
        #expect(SymptomSafety.shouldNudge(symptom: "chest pain", severity: 1))
        #expect(SymptomSafety.shouldNudge(symptom: "Fatigue", severity: 8))
        #expect(!SymptomSafety.shouldNudge(symptom: "Fatigue", severity: 7))
        #expect(!SymptomSafety.shouldNudge(symptom: "Headache", severity: 4))
    }

    @Test func chipsPutThePersonsOwnSymptomsFirst() {
        let logs = [
            SymptomLog(symptom: "tingling in toes", severity: 3, occurredAt: JournalTestClock.at(dayOffset: 0, 9)),
            SymptomLog(symptom: "Fatigue", severity: 3, occurredAt: JournalTestClock.at(dayOffset: 0, 8)),
        ]
        let chips = SymptomCatalog.chips(recent: logs)
        #expect(chips.first == "Tingling in toes")
        #expect(chips.filter { $0 == "Fatigue" }.count == 1)
        #expect(chips.count == SymptomCatalog.common.count + 1)
    }

    @Test func recentHighestLooksBackSixHours() {
        let logs = [
            SymptomLog(symptom: "Pain", severity: 8, occurredAt: JournalTestClock.at(dayOffset: 0, 6)),
            SymptomLog(symptom: "Pain", severity: 4, occurredAt: JournalTestClock.at(dayOffset: 0, 12)),
        ]
        #expect(SymptomInsights.recentHighest(logs, now: JournalTestClock.now) == 4)
        #expect(SymptomInsights.recentHighest([], now: JournalTestClock.now) == nil)
    }
}

@Suite("Today — next items")
@MainActor
struct JournalTodayDigestTests {
    @Test func sampleDayPicksTheNextReminder() throws {
        let store = LeafyStore(inMemory: true)
        SampleData.seed(store, now: JournalTestClock.now)
        let digest = TodayDigest.make(medications: store.medications, doseLogs: store.doseLogs, symptoms: store.symptomLogs,
                                      appointments: store.appointments, reminders: store.reminders, now: JournalTestClock.now)
        #expect(digest.dueCount == 0)
        #expect(digest.upcomingDoses.first?.medicationName == "Ondansetron")
        #expect(digest.upcomingDoses.first?.scheduledFor == JournalTestClock.at(dayOffset: 0, 20))
        #expect(digest.takenToday == digest.scheduledToday - 1)
        #expect(digest.nextAppointment?.title == "Oncology follow-up")
        #expect(digest.appointmentToday == nil)
        #expect(digest.todaysSymptoms.map(\.symptom) == ["Fatigue"])
        #expect(digest.recentSeverity == 3)
        #expect(digest.reminders.map(\.text) == ["Drink a glass of water", "Call the pharmacy about the refill"])
        #expect(!digest.isBrandNew)
        guard case .reminder(let reminder) = digest.nextThing else {
            Issue.record("Expected the 15:00 reminder to be next, got \(String(describing: digest.nextThing))")
            return
        }
        #expect(reminder.text == "Drink a glass of water")
    }

    @Test func dueDoseAlwaysComesFirst() {
        let medication = Medication(name: "Ondansetron", dose: "8 mg", schedule: MedicationSchedule(times: ["13:30"]),
                                    createdAt: JournalTestClock.at(dayOffset: -10, 9))
        let reminder = Reminder(text: "Water", dueAt: JournalTestClock.at(dayOffset: 0, 13, 45))
        let digest = TodayDigest.make(medications: [medication], doseLogs: [], symptoms: [], appointments: [],
                                      reminders: [reminder], now: JournalTestClock.now)
        #expect(digest.dueCount == 1)
        guard case .dose(let dose) = digest.nextThing else {
            Issue.record("Expected the due dose")
            return
        }
        #expect(dose.medicationName == "Ondansetron")

        let cue = LeafyCue.pick(digest.cueContext(name: "Sam", sleepAtNight: true))
        #expect(cue.mood == .notify)
    }

    @Test func brandNewPersonHasNothingNext() {
        let digest = TodayDigest.make(medications: [], doseLogs: [], symptoms: [], appointments: [], reminders: [],
                                      now: JournalTestClock.now)
        #expect(digest.isBrandNew)
        #expect(digest.nextThing == nil)
        #expect(!digest.hasMedications)
        #expect(!digest.allDosesLogged)
    }

    @Test func appointmentTodayAndAllDosesLogged() {
        let medication = Medication(name: "Vitamin D", dose: "1000 IU", schedule: MedicationSchedule(times: ["09:00"]),
                                    createdAt: JournalTestClock.at(dayOffset: -10, 9))
        let log = DoseLog(medicationId: medication.id, scheduledFor: JournalTestClock.at(dayOffset: 0, 9),
                          takenAt: JournalTestClock.at(dayOffset: 0, 9, 5))
        let appointment = Appointment(title: "Scan", startsAt: JournalTestClock.at(dayOffset: 0, 16))
        let digest = TodayDigest.make(medications: [medication], doseLogs: [log], symptoms: [], appointments: [appointment],
                                      reminders: [], now: JournalTestClock.now)
        #expect(digest.allDosesLogged)
        #expect(digest.appointmentToday?.title == "Scan")
        #expect(digest.nextThing == .appointment(appointment))
    }

    @Test func reminderDoneFinishesOrRollsDaily() {
        let once = Reminder(text: "Call", dueAt: JournalTestClock.at(dayOffset: 0, 15))
        let finished = once.markedDone(at: JournalTestClock.now)
        #expect(finished.status == .fired)
        #expect(finished.firedAt == JournalTestClock.now)
        #expect(finished.dueAt == once.dueAt)

        let daily = Reminder(text: "Water", dueAt: JournalTestClock.at(dayOffset: 0, 15), repeatRule: .daily)
        let rolled = daily.markedDone(at: JournalTestClock.now)
        #expect(rolled.status == .scheduled)
        #expect(rolled.dueAt == JournalTestClock.at(dayOffset: 1, 15))
    }
}

@Suite("Journal — medications and questions")
struct JournalMedicationTests {
    @Test func scheduleWording() {
        #expect(MedicationWording.schedule(MedicationSchedule(times: [])) == "When needed")
        #expect(MedicationWording.schedule(MedicationSchedule(times: ["08:00"])).hasPrefix("Every day at "))
        #expect(MedicationWording.schedule(MedicationSchedule(times: ["09:00"], days: .weekdays([1, 2]))).hasPrefix("Mon, Tue at "))
        #expect(MedicationWording.sortedTimes(["20:00", "08:00", "08:00", "nope", "7:5"]) == ["07:05", "08:00", "20:00"])
    }

    @Test func historyShowsExtraDosesAndCounts() {
        let medication = Medication(name: "Ondansetron", dose: "8 mg", schedule: MedicationSchedule(times: ["08:00"]),
                                    createdAt: JournalTestClock.at(dayOffset: -10, 9))
        let logs = [
            DoseLog(medicationId: medication.id, scheduledFor: JournalTestClock.at(dayOffset: 0, 8),
                    takenAt: JournalTestClock.at(dayOffset: 0, 8, 10)),
            DoseLog(medicationId: medication.id, scheduledFor: JournalTestClock.at(dayOffset: -1, 8), takenAt: nil,
                    status: .skipped),
            // Extra dose in the afternoon, far from the 08:00 slot.
            DoseLog(medicationId: medication.id, scheduledFor: nil, takenAt: JournalTestClock.at(dayOffset: 0, 13)),
        ]
        let history = MedicationInsights.history(for: medication, logs: logs, days: 3, now: JournalTestClock.now)
        #expect(history.count == 3)
        let today = history[0]
        #expect(today.entries.count == 2)
        #expect(today.entries.first?.isExtra == true)
        #expect(history[1].entries.first?.state == .skipped)
        #expect(history[2].entries.first?.state == .notLogged)

        let range = SymptomInsights.window(days: 3, now: JournalTestClock.now)
        let counts = MedicationInsights.counts(for: medication, logs: logs, range: range, now: JournalTestClock.now)
        #expect(counts.taken == 1)
        #expect(counts.skipped == 1)
        #expect(counts.notLogged == 1)
        #expect(counts.extra == 1)
        #expect(counts.percent == 33)
    }

    @Test func adherenceDayLabelReadsNaturally() {
        let tuesday = JournalTestClock.date(2026, 11, 24, 0)
        let label = MedicationInsights.adherenceLabel(DayAdherence(day: tuesday, scheduled: 3, taken: 2, skipped: 0))
        #expect(label == "Tuesday: 2 of 3 taken")
        let empty = MedicationInsights.adherenceLabel(DayAdherence(day: tuesday, scheduled: 0, taken: 0, skipped: 0))
        #expect(empty == "Tuesday: no doses scheduled")
    }

    @Test func parsesSuggestedQuestions() {
        let reply = """
            Here are some questions you could ask:
            1. Is my tiredness expected at this stage?
            - "What can help with the nausea in the evenings?"
            • Should I worry about the tingling?
            2) Is my tiredness expected at this stage?
            Can I keep taking vitamin D?
            Is it okay to exercise on infusion days?
            Who do I call if it gets worse at night?
            This sixth question is past the limit?
            """
        let questions = AppointmentQuestionIdeas.parse(reply, existing: ["Should I worry about the tingling?"])
        #expect(questions == [
            "Is my tiredness expected at this stage?",
            "What can help with the nausea in the evenings?",
            "Can I keep taking vitamin D?",
            "Is it okay to exercise on infusion days?",
            "Who do I call if it gets worse at night?",
        ])
        #expect(questions.count <= AppointmentQuestionIdeas.maxSuggestions)
    }

    @Test func offlineIdeasUseTheJournal() {
        let summaries = SymptomInsights.summaries([
            SymptomLog(symptom: "Fatigue", severity: 7, occurredAt: JournalTestClock.now),
        ])
        let ideas = AppointmentQuestionIdeas.offline(symptoms: summaries, medications: [], existing: [])
        #expect(ideas.first == "Is the fatigue I've had expected with my treatment?")
        #expect(ideas.contains("What can I do when the fatigue is bad?"))
        #expect(ideas.count <= AppointmentQuestionIdeas.maxSuggestions)
    }
}
