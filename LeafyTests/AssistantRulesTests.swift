import AVFoundation
import Contacts
import Foundation
@testable import Leafy
import LeafyAssistantKit
import LeafyCore
import Testing

@Suite("Assistant rules: doses, urgent replies, permissions")
@MainActor
struct AssistantRulesTests {
    private let helper = AssistantExecutorTests()

    private func time(_ hour: Int, _ minute: Int = 0) -> Date { AssistantExecutorTests.today(hour, minute) }

    private func store(_ medication: Medication = AssistantExecutorTests.ondansetron) -> LeafyStore {
        let store = LeafyStore(inMemory: true)
        store.save(medication)
        return store
    }

    private func take(_ store: LeafyStore, at now: Date, input: JSONValue = ["medicationId": "med-1"]) async -> String {
        await helper.makeExecutor(store, now: now).run(AssistantToolCall(name: "log_dose", input: input), tainted: false).reply
    }

    @Test func contactsAreKnownByFullNameFirstNameAndNickname() {
        let contact = CNMutableContact()
        contact.givenName = "Maya"
        contact.familyName = "Smith"
        contact.nickname = "Mimi"
        #expect(AssistantContactLookup.spokenNames(for: contact) == ["maya smith", "maya", "mimi"])
        #expect(AssistantContactLookup.spokenNames(for: CNMutableContact()).isEmpty)
    }

    @Test func aDoseThatIsNotDueIsNeverMarked() async {
        let store = store()
        store.logDose(medicationId: "med-1", scheduledFor: time(8), at: time(8, 5))
        let reply = await take(store, at: time(14))
        #expect(store.doseLogs.count == 1)
        #expect(reply.contains("already logged"))
        // At 5 PM the 8 PM dose is near, but not near enough to mark.
        let early = await take(store, at: time(17, 30))
        #expect(store.doseLogs.count == 1)
        #expect(early.contains("isn't due yet"))
    }

    @Test func sayingItTwiceDoesNotMarkADoseMissedEarlier() async {
        let store = LeafyStore(inMemory: true)
        store.save(Medication(id: "med-1", name: "Ondansetron", dose: "8 mg",
                              schedule: MedicationSchedule(times: ["08:00", "12:00"]), createdAt: .distantPast))
        _ = await take(store, at: time(12, 1))
        let again = await take(store, at: time(12, 3))
        #expect(store.doseLogs.map(\.scheduledFor) == [time(12)])
        #expect(again.contains("already logged"))
    }

    @Test func takingItTwiceSaysItIsAlreadyLogged() async {
        let store = store()
        _ = await take(store, at: time(8, 5))
        let reply = await take(store, at: time(8, 20))
        #expect(store.doseLogs.count == 1)
        #expect(reply.contains("already logged"))
        #expect(reply.contains(AssistantSpoken.time(time(8, 5))))
    }

    @Test func aDoseDueSoonCanBeTaken() async {
        let store = store()
        _ = await take(store, at: time(19, 30))
        #expect(store.doseLogs.first?.scheduledFor == time(20))
    }

    @Test func stoppedMedicinesAreNotLogged() async {
        var stopped = AssistantExecutorTests.ondansetron
        stopped.active = false
        let store = store(stopped)
        store.save(AssistantExecutorTests.dexamethasone)
        _ = await take(store, at: time(8, 30), input: .object([:]))
        #expect(store.doseLogs.map(\.medicationId) == ["med-2"])
    }

    @Test func aModelFailureNeverReplacesUrgentAdvice() throws {
        let advice = try #require(EmergencyAdvice.check("I have a fever of 101 and chills", regionCode: "US"))
        let failed = AssistantRunOutcome(reply: "The on-device model ran into a problem.", ok: false, mode: .ask,
                                         status: .error, failed: true)
        let result = AssistantSession.afterEmergency(failed, advice: advice)
        #expect(result.reply == advice.fallbackReply)
        #expect(!result.failed)
        let fine = AssistantRunOutcome(reply: "Logged your fever.", ok: true, mode: .command, status: .ok)
        #expect(AssistantSession.afterEmergency(fine, advice: advice).reply == "Logged your fever.")

        let severe = try #require(EmergencyAdvice.check("I can't breathe", regionCode: "US"))
        var partly = failed
        partly.actions = [AssistantActionRecord(tool: "log_symptom", title: "Logged", ok: true)]
        #expect(AssistantSession.afterEmergency(partly, advice: severe).reply == "Please call 911 now. I did save what I could.")
    }

    @Test func remindersSayPlainlyWhenNotificationsAreOff() async {
        let call = AssistantToolCall(name: "set_timer", input: ["minutes": 5])
        let off = await helper.makeExecutor(LeafyStore(inMemory: true), notifications: false).run(call, tainted: false)
        #expect(off.reply.contains("Notifications are off"))
        let on = await helper.makeExecutor(LeafyStore(inMemory: true)).run(call, tainted: false)
        #expect(!on.reply.contains("Notifications are off"))
    }

    @Test func makeItASevenChangesTheSameLog() async {
        let store = LeafyStore(inMemory: true)
        let first = helper.makeExecutor(store)
        _ = await first.run(AssistantToolCall(name: "log_symptom", input: ["symptom": "Headache"]), tainted: false)
        let second = helper.makeExecutor(store)
        second.amendableSymptomId = first.loggedSymptom?.id
        _ = await second.run(AssistantToolCall(name: "log_symptom", input: ["symptom": "Headache", "severity": 7, "amend": true]),
                             tainted: false)
        #expect(store.symptomLogs.map(\.severity) == [7])
    }

    @Test func urgentSymptomsAreNotCalledModerate() {
        #expect(!AssistantToolExecutor.symptomReply("Chest pain", severity: 5, guessed: true).contains("moderate"))
        #expect(AssistantToolExecutor.symptomReply("Nausea", severity: 5, guessed: true).contains("moderate"))
    }

    @Test func replacingAFactAsksFirst() async {
        let store = LeafyStore(inMemory: true)
        let call: (String) -> AssistantToolCall = { AssistantToolCall(name: "remember_fact", input: ["label": "Allergy", "value": .string($0)]) }
        _ = await helper.makeExecutor(store).run(call("penicillin"), tainted: false)
        _ = await helper.makeExecutor(store, confirm: false).run(call("latex"), tainted: false)
        #expect(store.facts.map(\.value) == ["penicillin"])
    }

    @Test func cloudIsOnlyUsedWithConsent() {
        func route(_ consented: AIProviderChoice?, ready: Bool = false, key: Bool = true) -> AIProviderChoice {
            CloudConsent.route(chosen: .onDevice, onDeviceReady: ready, consented: consented) { _ in key }
        }
        #expect(route(nil) == .onDevice)
        #expect(route(.claude) == .claude)
        #expect(route(.claude, ready: true) == .onDevice)
        #expect(route(.claude, key: false) == .onDevice)
    }

    @Test func missingModelFilesReadAsStillGettingReady() {
        let inner = NSError(domain: "com.apple.UnifiedAssetFramework.ModelCatalog", code: 5000,
                            userInfo: [NSLocalizedDescriptionKey: "There are no underlying assets"])
        let outer = NSError(domain: "FoundationModels.LanguageModelSession.GenerationError", code: -1,
                            userInfo: [NSUnderlyingErrorKey: inner])
        #expect(OnDeviceModel.isMissingAssets(outer))
        #expect(OnDeviceModel.isMissingAssets(inner))
        #expect(!OnDeviceModel.isMissingAssets(NSError(domain: NSURLErrorDomain, code: -1009)))
    }

    @Test func wordsSaidBeforeTheRecognizerIsReadyAreKept() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160))
        buffer.frameLength = 160
        buffer.floatChannelData?[0][3] = 0.5
        let pipe = SpeechAudioPipe { _ in }
        pipe.handle(buffer)
        pipe.handle(buffer)
        #expect(pipe.backlogCount == 2)
        let copy = try #require(SpeechAudioPipe.copy(buffer))
        #expect(copy.floatChannelData?[0][3] == 0.5)
        pipe.attach { _ in }
        #expect(pipe.backlogCount == 0)
    }

    @Test func deletedOrStoppedTimersLeaveTheLockScreen() {
        let now = time(12)
        let ends = ["gone": time(13), "done": time(13), "running": time(13), "rang": time(11)]
        let reminders = [
            Reminder(id: "done", kind: .timer, text: "Tea", dueAt: time(13), status: .cancelled),
            Reminder(id: "running", kind: .timer, text: "Rest", dueAt: time(13)),
            Reminder(id: "rang", kind: .timer, text: "Eggs", dueAt: time(11), status: .fired),
        ]
        #expect(LiveActivityController.timersToCancel(ends, reminders: reminders, now: now) == ["done", "gone"])
    }

    /// A call took the microphone in the middle of an urgent sentence.
    @Test func anInterruptedUrgentSentenceStillGetsItsAdvice() {
        let session = AssistantSession()
        session.heardInterruption("I can't breathe")
        #expect(session.emergency?.reasons == [.breathing])
        #expect(session.transcript == "I can't breathe")
    }
}
