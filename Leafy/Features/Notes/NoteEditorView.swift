import LeafyCore
import SwiftUI

/// Write, dictate, pin, share or delete one note. Saves by itself as you go (nothing to lose).
struct NoteEditorView: View {
    let noteId: String

    @Environment(LeafyStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft = NoteDraft()
    @State private var hasLoaded = false
    @State private var isConfirmingDelete = false
    @State private var isDeleted = false
    @FocusState private var focus: Field?

    private enum Field { case title, body }
    private static let autosaveDelay: Duration = .milliseconds(800)

    private var existing: Note? { store.item(Note.self, id: noteId) }

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.m) {
            TextField("Title (optional)", text: $draft.title.value, axis: .vertical)
                .font(.lfTitle)
                .foregroundStyle(Color.lfInk)
                .lineLimit(1...3)
                .focused($focus, equals: .title)
                .submitLabel(.next)
                .onSubmit { focus = .body }
                .accessibilityLabel("Title, optional")
            ChatDictationTranscript()
            ZStack(alignment: .topLeading) {
                if draft.body.value.isEmpty {
                    Text("Write or dictate your note")
                        .font(.lfBody)
                        .foregroundStyle(Color.lfInkFaint)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .accessibilityHidden(true)
                }
                TextEditor(text: $draft.body.value)
                    .font(.lfBody)
                    .foregroundStyle(Color.lfInk)
                    .scrollContentBackground(.hidden)
                    .focused($focus, equals: .body)
                    .accessibilityLabel("Note")
            }
            .frame(maxHeight: .infinity)
            footer
        }
        .padding(.horizontal, LeafySpacing.l)
        .padding(.top, LeafySpacing.s)
        .leafyScreenBackground()
        .navigationTitle(existing == nil ? "New note" : "Note")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .confirmationDialog("Delete this note?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete note", role: .destructive, action: deleteNote)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It's removed from this iPhone and your synced devices.")
        }
        .onAppear(perform: load)
        .task(id: draftKey) {
            guard hasLoaded else { return }
            try? await Task.sleep(for: Self.autosaveDelay)
            guard !Task.isCancelled else { return }
            saveIfNeeded()
        }
        .onChange(of: existing) { _, note in draft.absorb(note) }
        .onDisappear {
            DictationTake.commit()
            saveIfNeeded()
        }
    }

    private var footer: some View {
        HStack(spacing: LeafySpacing.m) {
            ChatDictationControl { words in draft.body.value = ChatTextJoin.append(words, to: draft.body.value) }
            VStack(alignment: .leading, spacing: 2) {
                if let existing {
                    Text("Saved \(existing.updatedAt.formatted(.dateTime.day().month(.abbreviated).hour().minute()))")
                        .font(.footnote)
                        .foregroundStyle(Color.lfInkFaint)
                } else {
                    Text("Saves as you write")
                        .font(.footnote)
                        .foregroundStyle(Color.lfInkFaint)
                }
            }
            Spacer()
        }
        .padding(.bottom, LeafySpacing.s)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                draft.pinned.value.toggle()
                saveIfNeeded()
            } label: {
                Image(systemName: draft.pinned.value ? "pin.fill" : "pin")
                    .frame(minWidth: LeafySpacing.target, minHeight: LeafySpacing.target)
            }
            .accessibilityLabel(draft.pinned.value ? "Unpin note" : "Pin note")
            Menu {
                ShareLink(item: NotesShare.text(for: currentNote())) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .disabled(draft.isBlank)
                Button(role: .destructive) { isConfirmingDelete = true } label: {
                    Label("Delete note", systemImage: "trash")
                }
                .disabled(existing == nil)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(minWidth: LeafySpacing.target, minHeight: LeafySpacing.target)
            }
            .accessibilityLabel("Note options")
        }
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("Done") { focus = nil }
        }
    }

    private var draftKey: String { "\(draft.title.value)\u{1F}\(draft.body.value)\u{1F}\(draft.pinned.value)" }

    private func load() {
        guard !hasLoaded else { return }
        if existing == nil { focus = .body }
        draft.absorb(existing)
        hasLoaded = true
    }

    private func currentNote() -> Note {
        NotesDraft.note(id: noteId, title: draft.title.value, body: draft.body.value, pinned: draft.pinned.value,
                        existing: existing)
    }

    private func saveIfNeeded() {
        guard hasLoaded, !isDeleted else { return }
        draft.absorb(existing)
        guard let next = draft.noteToSave(id: noteId, stored: existing), store.save(next) else { return }
        draft.didSave(next)
    }

    private func deleteNote() {
        isDeleted = true
        guard existing == nil || store.delete(Note.self, id: noteId) else {
            isDeleted = false
            return
        }
        dismiss()
    }
}

/// Turns editor fields into a `Note` (title optional → first words of the body).
enum NotesDraft {
    static func note(id: String, title: String, body: String, pinned: Bool, existing: Note?, now: Date = Date()) -> Note {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        var note = existing ?? Note(id: id, title: "", body: "", source: .manual, createdAt: now)
        note.title = cleanTitle.isEmpty ? capitalized(Note.title(from: cleanBody)) : cleanTitle
        note.body = cleanBody
        note.pinned = pinned
        note.updatedAt = now
        return note
    }

    static func capitalized(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}

#Preview {
    NavigationStack { NoteEditorView(noteId: "new") }.notesPreviewEnvironment()
}
