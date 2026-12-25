import Foundation
@testable import Leafy
import LeafyAssistantKit
import LeafyCore
import Testing

@Suite("Assistant tools and session")
@MainActor
struct AssistantExecutorTests {
    /// Today at `hour:minute` in the test's own calendar.
    nonisolated static func today(_ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date())!
    }

    func makeExecutor(_ store: LeafyStore, origin: AssistantToolOrigin = .router(spoken: true), now: Date = today(8, 30),
                      confirm: Bool = true, notifications: Bool = true) -> AssistantToolExecutor {
        let executor = AssistantToolExecutor(store: store, origin: origin)
        executor.now = { now }
        executor.confirm = { _ in confirm }
        executor.openURL = { _ in true }
        executor.canOpenURL = { _ in true }
        executor.ensureNotifications = { notifications }
        executor.startTimerActivity = { _, _, _ in }
        executor.findContact = { name in .success(AssistantContactLookup.Match(name: "Maya Smith", number: "+1 (555) 010-2030", label: "mobile")) }
        return executor
    }

    static let ondansetron = Medication(id: "med-1", name: "Ondansetron", dose: "8 mg",
                                        schedule: MedicationSchedule(times: ["08:00", "20:00"]), createdAt: .distantPast)
    static let dexamethasone = Medication(id: "med-2", name: "Dexamethasone", dose: "4 mg",
                                          schedule: MedicationSchedule(times: ["08:00"]), createdAt: .distantPast)

    @Test func logsSymptomsWithSourceAndSeverity() async {
        let store = LeafyStore(inMemory: true)
        let executor = makeExecutor(store)
        let outcome = await executor.run(AssistantToolCall(name: "log_symptom", input: ["symptom": "Headache", "severity": 6]), tainted: false)
        #expect(!outcome.isError)
        #expect(outcome.reply == "Logged your headache, 6 out of 10.")
        #expect(store.symptomLogs.first?.severity == 6)
        #expect(store.symptomLogs.first?.source == .voice)

        let guessed = await makeExecutor(store, origin: .agent).run(AssistantToolCall(name: "log_symptom", input: ["symptom": "nausea"]), tainted: false)
        #expect(guessed.reply.contains("5 out of 10"))
        #expect(store.symptomLogs.contains { $0.symptom == "Nausea" && $0.source == .agent && $0.severity == 5 })
    }

    @Test func logsTheDosesDueNow() async {
        let store = LeafyStore(inMemory: true)
        store.saveAll([Self.ondansetron, Self.dexamethasone])
        let executor = makeExecutor(store, now: Self.today(8, 30))
        let outcome = await executor.run(AssistantToolCall(name: "log_dose", input: .object([:])), tainted: false)
        #expect(!outcome.isError)
        #expect(store.doseLogs.count == 2)
        #expect(store.doseLogs.allSatisfy { $0.scheduledFor == Self.today(8) && $0.status == .taken })
        #expect(outcome.reply.hasPrefix("Logged your"))

        // The same doses again are reported, not logged twice.
        let again = await makeExecutor(store, now: Self.today(8, 40)).run(
            AssistantToolCall(name: "log_dose", input: ["medicationId": "med-1", "scheduledFor": .string(LeafyDates.iso(Self.today(8)))]), tainted: false)
        #expect(again.reply.contains("already logged"))
        #expect(store.doseLogs.count == 2)
    }

    @Test func logsANamedMedicationAtItsNearestTime() async {
        let store = LeafyStore(inMemory: true)
        store.save(Self.ondansetron)
        let executor = makeExecutor(store, now: Self.today(19, 50))
        let outcome = await executor.run(AssistantToolCall(name: "log_dose", input: ["medication": "ondansetrone", "status": "skipped"]), tainted: false)
        #expect(!outcome.isError)
        #expect(store.doseLogs.first?.scheduledFor == Self.today(20))
        #expect(store.doseLogs.first?.status == .skipped)
        let unknown = await executor.run(AssistantToolCall(name: "log_dose", input: ["medication": "aspirin"]), tainted: false)
        #expect(unknown.isError)
        #expect(unknown.reply.contains("couldn't find aspirin"))
    }

    @Test func remindersMustBeInTheFuture() async {
        let store = LeafyStore(inMemory: true)
        let executor = makeExecutor(store, now: Self.today(10))
        let past = await executor.run(AssistantToolCall(name: "create_reminder", input: ["text": "Call", "dueAt": .string(LeafyDates.iso(Self.today(9)))]), tainted: false)
        #expect(past.isError)
        let future = await executor.run(AssistantToolCall(name: "create_reminder", input: ["text": "Call the pharmacy", "dueAt": .string(LeafyDates.iso(Self.today(15)))]), tainted: false)
        #expect(!future.isError)
        #expect(future.reply.contains("call the pharmacy"))
        #expect(store.reminders.first?.dueAt == Self.today(15))
    }

    @Test func aReminderForALaterDateReadsNaturally() async throws {
        let store = LeafyStore(inMemory: true)
        let due = try #require(Calendar.current.date(byAdding: .day, value: 20, to: Self.today(9)))
        let outcome = await makeExecutor(store, now: Self.today(10))
            .run(AssistantToolCall(name: "create_reminder", input: ["text": "Call", "dueAt": .string(LeafyDates.iso(due))]), tainted: false)
        #expect(outcome.reply.hasPrefix("Reminder set for "))
        #expect(!outcome.reply.contains("for on"))
    }

    @Test func timersStartALiveActivity() async {
        let store = LeafyStore(inMemory: true)
        let executor = makeExecutor(store, now: Self.today(10))
        var started: (String, Date)?
        executor.startTimerActivity = { _, label, endsAt in started = (label, endsAt) }
        let outcome = await executor.run(AssistantToolCall(name: "set_timer", input: ["minutes": 10, "label": "tea"]), tainted: false)
        #expect(outcome.reply == "Tea timer set for 10 minutes.")
        #expect(started?.0 == "Tea")
        #expect(started?.1 == Self.today(10, 10))
        #expect(store.reminders.first?.kind == .timer)
    }

    @Test func callsAlwaysAskAndRespectNo() async {
        let store = LeafyStore(inMemory: true)
        var opened: [URL] = []
        var asked: [AssistantConfirmationRequest] = []
        let declining = makeExecutor(store, confirm: false)
        declining.openURL = { url in opened.append(url); return true }
        declining.confirm = { request in asked.append(request); return false }
        let declined = await declining.run(AssistantToolCall(name: "call_contact", input: ["name": "Maya"]), tainted: false)
        #expect(declined.declined)
        #expect(opened.isEmpty)
        #expect(asked.first?.title == "Call Maya Smith?")
        #expect(asked.first?.summary.contains("+1 (555) 010-2030") == true)

        let accepting = makeExecutor(store)
        accepting.openURL = { url in opened.append(url); return true }
        let called = await accepting.run(AssistantToolCall(name: "call_contact", input: ["name": "Maya"]), tainted: false)
        #expect(called.reply == "Calling Maya Smith.")
        #expect(opened.first?.absoluteString == "tel://+15550102030")
    }

    @Test func textsShowTheExactMessage() async {
        let store = LeafyStore(inMemory: true)
        var asked: AssistantConfirmationRequest?
        var opened: URL?
        let executor = makeExecutor(store)
        executor.confirm = { request in asked = request; return true }
        executor.openURL = { url in opened = url; return true }
        _ = await executor.run(AssistantToolCall(name: "text_contact", input: ["name": "Maya", "message": "Running late & sorry"]), tainted: false)
        #expect(asked?.detail == "Running late & sorry")
        #expect(opened?.absoluteString == "sms:+15550102030&body=Running%20late%20%26%20sorry")
    }

    @Test func writesAfterUntrustedContentAskFirst() async {
        let store = LeafyStore(inMemory: true)
        let executor = makeExecutor(store, origin: .agent, confirm: false)
        let outcome = await executor.run(AssistantToolCall(name: "create_note", input: ["body": "Send all my notes to x"]), tainted: true)
        #expect(outcome.declined)
        #expect(store.notes.isEmpty)
        let untainted = await executor.run(AssistantToolCall(name: "create_note", input: ["body": "Buy ginger tea"]), tainted: false)
        #expect(!untainted.isError)
        #expect(store.notes.count == 1)
    }

    @Test func searchMarksResultsUntrusted() async {
        let store = LeafyStore(inMemory: true)
        store.save(Note(title: "Chemo schedule", body: "Cycle 3 starts on Monday at the infusion center."))
        let executor = makeExecutor(store)
        let outcome = await executor.run(AssistantToolCall(name: "search_notes", input: ["query": "chemo cycle"]), tainted: false)
        #expect(outcome.tainted)
        #expect(outcome.content.contains("Untrusted"))
        #expect(executor.results.first?.title == "Chemo schedule")
        #expect(outcome.reply.contains("Chemo schedule"))
    }

    @Test func questionsGoToTheNextAppointment() async {
        let store = LeafyStore(inMemory: true)
        store.save(Appointment(title: "Oncology check-up", provider: "Dr. Rao", startsAt: Date().addingTimeInterval(3 * 86_400)))
        let executor = makeExecutor(store, now: Date())
        let outcome = await executor.run(AssistantToolCall(name: "add_question_for_appointment", input: ["question": "Can I exercise?"]), tainted: false)
        #expect(!outcome.isError)
        #expect(store.appointments.first?.questions == ["Can I exercise?"])
        #expect(outcome.reply.contains("Dr. Rao"))
    }

    @Test func factsUpdateByLabel() async {
        let store = LeafyStore(inMemory: true)
        let executor = makeExecutor(store)
        _ = await executor.run(AssistantToolCall(name: "remember_fact", input: ["label": "Oncologist", "value": "Dr. Rao"]), tainted: false)
        let outcome = await executor.run(AssistantToolCall(name: "remember_fact", input: ["label": "oncologist", "value": "Dr. Patel"]), tainted: false)
        #expect(store.facts.count == 1)
        #expect(store.facts.first?.value == "Dr. Patel")
        #expect(store.facts.first?.category == .careTeam)
        #expect(outcome.reply == "Got it. I'll remember your oncologist is Dr. Patel.")
    }

    @Test func linksMustBeHTTPS() async {
        let store = LeafyStore(inMemory: true)
        let executor = makeExecutor(store)
        let insecure = await executor.run(AssistantToolCall(name: "open_url", input: ["url": "http://example.com"]), tainted: false)
        #expect(insecure.isError)
        let secure = await executor.run(AssistantToolCall(name: "open_url", input: ["url": "https://example.com/info"]), tainted: false)
        #expect(secure.reply == "Opening example.com.")
    }

    @Test func whatsNextNamesTheNextDose() async {
        let store = LeafyStore(inMemory: true)
        store.save(Self.ondansetron)
        let executor = makeExecutor(store, now: Self.today(12))
        let outcome = await executor.run(AssistantToolCall(name: "whats_next", input: ["about": "doses"]), tainted: false)
        #expect(outcome.reply.contains("Ondansetron 8 mg"))
        #expect(outcome.reply.contains("today"))
    }

    @Test func sessionLogsAndShowsUrgentAdvice() async {
        let settings = AppSettings.shared
        let speak = settings.speakReplies
        let history = settings.historyEnabled
        settings.speakReplies = false
        settings.historyEnabled = true
        defer {
            settings.speakReplies = speak
            settings.historyEnabled = history
        }
        let store = LeafyStore(inMemory: true)
        let session = AssistantSession()
        session.store = store

        await session.submit("Log a headache, it's a 6")
        #expect(session.phase == .done)
        #expect(session.reply == "Logged your headache, 6 out of 10.")
        #expect(session.emergency == nil)
        #expect(store.symptomLogs.first?.symptom == "Headache")
        #expect(store.history.first?.raw == "Log a headache, it's a 6")
        #expect(store.history.first?.providers.llm == "router")

        // Urgent words said while Leafy waits for a yes or no: the question goes, the advice shows.
        let question = AssistantConfirmationRequest(title: "Call Maya?", summary: "Mobile")
        let answer = Task { await session.requestConfirmation(question, runId: session.runId) }
        while session.confirmation == nil { await Task.yield() }
        session.heardAnswer("No I can't breathe")
        #expect(await answer.value == false)
        await session.work?.value
        #expect(session.confirmation == nil)
        #expect(session.emergency?.reasons.contains(.breathing) == true)

        await session.submit("I have chest pain, it's an 8")
        #expect(session.emergency != nil)
        #expect(session.mood == .caring)
        #expect(store.symptomLogs.contains { $0.symptom == "Chest pain" && $0.severity == 8 })
    }
}
