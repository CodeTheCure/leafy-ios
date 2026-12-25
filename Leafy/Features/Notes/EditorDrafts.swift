import Foundation
import LeafyCore

/// One field being edited while the saved value can change underneath it (sync, voice, another
/// screen). Untouched fields follow the saved value; edited ones keep what the person typed.
struct FieldDraft<Value: Equatable>: Equatable {
    var value: Value
    /// What the field held when it was last in step with the saved value.
    private var clean: Value
    private var stored: Value

    init(_ value: Value) {
        self.value = value
        clean = value
        stored = value
    }

    var isEdited: Bool { value != clean }

    mutating func absorb(_ saved: Value) {
        guard saved != stored else { return }
        if !isEdited {
            value = saved
            clean = saved
        }
        stored = saved
    }

    mutating func didSave(_ saved: Value) {
        clean = value
        stored = saved
    }
}

/// The note editor's fields.
struct NoteDraft: Equatable {
    var title = FieldDraft("")
    var body = FieldDraft("")
    var pinned = FieldDraft(false)
    private var wasSaved = false

    var isBlank: Bool {
        title.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && body.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    mutating func absorb(_ note: Note?) {
        guard let note else { return }
        wasSaved = true
        title.absorb(note.title)
        body.absorb(note.body)
        pinned.absorb(note.pinned)
    }

    /// The record to write, or nil when there is nothing of the person's to save. A note deleted
    /// elsewhere is not brought back; an existing note can be emptied.
    func noteToSave(id: String, stored: Note?, now: Date = Date()) -> Note? {
        guard title.isEdited || body.isEdited || pinned.isEdited else { return nil }
        if stored == nil, wasSaved || isBlank { return nil }
        let next = NotesDraft.note(id: id, title: title.value, body: body.value, pinned: pinned.value,
                                   existing: stored, now: now)
        if let stored, stored.title == next.title, stored.body == next.body, stored.pinned == next.pinned { return nil }
        return next
    }

    mutating func didSave(_ note: Note) {
        wasSaved = true
        title.didSave(note.title)
        body.didSave(note.body)
        pinned.didSave(note.pinned)
    }
}
