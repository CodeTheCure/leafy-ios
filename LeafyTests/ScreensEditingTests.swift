import Foundation
@testable import Leafy
import LeafyCore
import Testing

@Suite("Screens: emergencies in Chat, editing and failed saves")
@MainActor
struct ScreensEditingTests {
    private let offline = ChatResponder(isReady: { false }, stream: { _, _, _ in "" })

    @Test func chatWarnsAtOnceWithoutAI() {
        let chat = ChatConversation(sessionId: "c1", store: LeafyStore(inMemory: true), knowledge: ChatKnowledge(),
                                    responder: offline)
        chat.send("I have crushing chest pain and I can't breathe")
        // Before the reply task has had a chance to run.
        #expect(chat.emergency != nil)
        chat.stop()
    }

    @Test func ordinaryQuestionsShowNoWarning() {
        let chat = ChatConversation(sessionId: "c2", store: LeafyStore(inMemory: true), knowledge: ChatKnowledge(),
                                    responder: offline)
        chat.send("When is my next appointment?")
        #expect(chat.emergency == nil)
        chat.stop()
    }

    @Test func untouchedFieldsFollowTheSavedNote() {
        let original = Note(id: "n", title: "Plan", body: "Old")
        var draft = NoteDraft()
        draft.absorb(original)
        var changed = original
        changed.body = "Added by voice"
        draft.absorb(changed)
        #expect(draft.body.value == "Added by voice")
        #expect(draft.noteToSave(id: "n", stored: changed) == nil)
    }

    @Test func typedFieldsWinAndTheRestStillFollow() throws {
        let original = Note(id: "n", title: "Plan", body: "Old")
        var draft = NoteDraft()
        draft.absorb(original)
        draft.body.value = "Typed here"
        var changed = original
        changed.title = "Renamed elsewhere"
        draft.absorb(changed)
        let saved = try #require(draft.noteToSave(id: "n", stored: changed))
        #expect(saved.title == "Renamed elsewhere" && saved.body == "Typed here")
    }

    @Test func anEmptiedNoteIsSavedButADeletedOneStaysDeleted() throws {
        let original = Note(id: "n", title: "Plan", body: "Old")
        var draft = NoteDraft()
        draft.absorb(original)
        draft.title.value = ""
        draft.body.value = ""
        #expect(draft.noteToSave(id: "n", stored: original)?.body == "")
        #expect(draft.noteToSave(id: "n", stored: nil) == nil)
    }

    @Test func aNewNoteKeepsTakingItsTitleFromTheBody() throws {
        var draft = NoteDraft()
        draft.body.value = "Ask"
        let first = try #require(draft.noteToSave(id: "n", stored: nil))
        draft.didSave(first)
        draft.absorb(first)
        #expect(draft.title.value.isEmpty)
        draft.body.value = "Ask about sleep"
        #expect(draft.noteToSave(id: "n", stored: first)?.title == "Ask about sleep")
    }

    @Test func appointmentNotesDoNotOverwriteWhatArrivedMeanwhile() {
        var notes = FieldDraft("")
        notes.absorb("Written by Leafy")
        #expect(notes.value == "Written by Leafy")
        #expect(!notes.isEdited)
    }

    @Test func aNoteThatFailedToSaveIsTriedAgain() throws {
        var draft = NoteDraft()
        draft.body.value = "Keep me"
        _ = try #require(draft.noteToSave(id: "n", stored: nil))
        // No didSave: the write failed.
        #expect(draft.noteToSave(id: "n", stored: nil)?.body == "Keep me")
    }

    @Test func dictatedWordsAreHandedOverOnce() {
        var heard: [String] = []
        let take = DictationTake { heard.append($0) }
        take.finish(" so far ")
        take.finish("so far and late")
        #expect(heard == ["so far"])
    }

    @Test func aDoseThatCannotBeSavedIsNotShownAsLogged() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("leafy-screens-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = LeafyStore(storage: .file(url))
        let medication = Medication(name: "Ondansetron", dose: "8 mg", schedule: MedicationSchedule(times: ["08:00"]))
        #expect(MedicationDoseActions.log(medication, scheduledFor: Date(), status: .taken, store: store) == nil)
        #expect(MedicationDoseActions.logNow(medication, store: store) == nil)
    }
}
