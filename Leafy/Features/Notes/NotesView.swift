import LeafyCore
import SwiftUI

/// The three parts of the Notes tab.
enum NotesSegment: String, CaseIterable, Identifiable {
    case notes, reminders, memory

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notes: return "Notes"
        case .reminders: return "Reminders"
        case .memory: return "Memory"
        }
    }

    var symbol: String {
        switch self {
        case .notes: return "note.text"
        case .reminders: return "bell"
        case .memory: return "lightbulb"
        }
    }
}

/// Screens pushed inside the Notes tab.
enum NotesRoute: Hashable {
    case note(String)
    case facts
    case dictionary
    case documents
    case addDocument
    case document(String)
}

/// Notes tab: notes, reminders and Leafy's memory (facts, personal dictionary, documents).
struct NotesView: View {
    @Environment(LeafyStore.self) private var store
    @Environment(AppModel.self) private var model
    @State private var isAddingReminder = false
    @State private var isAddingFact = false
    @State private var isAddingWord = false

    private var segment: NotesSegment { model.notesSegment }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.notesPath) {
            content
                .safeAreaInset(edge: .top, spacing: 0) { segmentPicker }
                .leafyScreenBackground()
                .navigationTitle(segment.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    TalkToLeafyToolbarItem()
                    ToolbarItem(placement: .topBarTrailing) { addButton }
                }
                .navigationDestination(for: NotesRoute.self, destination: destination)
        }
        .sheet(isPresented: $isAddingReminder) {
            ReminderEditorView(reminder: nil).leafySheetRoot()
        }
        .sheet(isPresented: $isAddingWord) {
            DictionaryEditorView(entry: nil).leafySheetRoot()
        }
        .sheet(isPresented: $isAddingFact) {
            FactEditorView(fact: nil).leafySheetRoot()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch segment {
        case .notes: NotesListView(onOpen: { model.notesPath.append(.note($0)) }, onNew: newNote)
        case .reminders: RemindersListView(onNew: { isAddingReminder = true })
        case .memory: MemoryHomeView(onOpen: { model.notesPath.append($0) })
        }
    }

    private var segmentPicker: some View {
        @Bindable var model = model
        return LeafySegmentPicker(selection: $model.notesSegment, symbol: \.symbol, title: \.title)
            .padding(.horizontal, LeafySpacing.l)
            .padding(.vertical, LeafySpacing.s)
            .background(Color.lfBg)
            .accessibilityLabel("Show notes, reminders or memory")
    }

    @ViewBuilder
    private var addButton: some View {
        switch segment {
        case .notes:
            Button(action: newNote) { addIcon }.accessibilityLabel("New note")
        case .reminders:
            Button { isAddingReminder = true } label: { addIcon }.accessibilityLabel("New reminder")
        case .memory:
            Menu {
                Button { isAddingFact = true } label: { Label("Add a fact", systemImage: "lightbulb") }
                Button { isAddingWord = true } label: { Label("Add a word", systemImage: "character.book.closed") }
                Button { model.notesPath.append(.addDocument) } label: { Label("Add a document", systemImage: "doc.badge.plus") }
            } label: { addIcon }
            .accessibilityLabel("Add to memory")
        }
    }

    private var addIcon: some View {
        Image(systemName: "plus")
            .frame(minWidth: LeafySpacing.target, minHeight: LeafySpacing.target)
    }

    @ViewBuilder
    private func destination(_ route: NotesRoute) -> some View {
        switch route {
        case .note(let id): NoteEditorView(noteId: id)
        case .facts: FactsListView()
        case .dictionary: DictionaryListView()
        case .documents: DocumentsListView(onOpen: openDocument)
        case .addDocument: DocumentsListView(onOpen: openDocument, startsImporting: true)
        case .document(let id): DocumentDetailView(documentId: id)
        }
    }

    private func newNote() {
        model.notesPath.append(.note(LeafyIds.make()))
    }

    private func openDocument(_ id: String) {
        model.notesPath.append(.document(id))
    }
}

#Preview {
    NotesView().notesPreviewEnvironment()
}
