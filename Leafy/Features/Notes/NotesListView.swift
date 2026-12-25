import LeafyCore
import SwiftUI

/// Searchable notes, pinned first. Search matches every word (case- and accent-insensitive) and
/// falls back to on-device ranked search (so "headaches" finds "headache").
struct NotesListView: View {
    var onOpen: (String) -> Void
    var onNew: () -> Void

    @Environment(LeafyStore.self) private var store
    @State private var query = ""
    @State private var pendingDelete: Note?

    var body: some View {
        let results = NotesSearch.filter(store.notes, query: query)
        List {
            Section {
                Button {
                    AppModel.shared.presentAssistant(listen: true)
                } label: {
                    LeafyRow(systemImage: "mic.fill", tint: .lfAccent, title: "Ask Leafy to take a note",
                             subtitle: "Say “Take a note: ask about the tingling”")
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.lfSurface1)
                .accessibilityHint("Opens Leafy and starts listening")
            }
            if store.notes.isEmpty {
                Section {
                    EmptyStateView(pose: "writing-notes", message: "Notes you write or say to Leafy appear here.",
                                   actionTitle: "Write a note", action: onNew)
                        .listRowBackground(Color.clear)
                }
            } else if results.isEmpty {
                Section {
                    Text("No notes match “\(query)”.")
                        .font(.lfBody)
                        .foregroundStyle(Color.lfInkMuted)
                        .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ForEach(results) { note in
                        Button { onOpen(note.id) } label: { NotesRow(note: note) }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.lfSurface1)
                            .swipeActions(edge: .leading) {
                                Button { togglePin(note) } label: {
                                    Label(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin")
                                }
                                .tint(.lfAccentStrong)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) { pendingDelete = note } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button { togglePin(note) } label: {
                                    Label(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin")
                                }
                                ShareLink(item: NotesShare.text(for: note)) { Label("Share", systemImage: "square.and.arrow.up") }
                                Button(role: .destructive) { pendingDelete = note } label: { Label("Delete", systemImage: "trash") }
                            }
                    }
                } header: {
                    if !query.isEmpty {
                        Text(results.count == 1 ? "1 note" : "\(results.count) notes")
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .searchable(text: $query, prompt: "Search notes")
        .confirmationDialog("Delete this note?", isPresented: deleteBinding, titleVisibility: .visible,
                            presenting: pendingDelete) { note in
            Button("Delete “\(note.title)”", role: .destructive) { store.delete(note) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It's removed from this iPhone and your synced devices.")
        }
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private func togglePin(_ note: Note) {
        var next = note
        next.pinned.toggle()
        next.updatedAt = Date()
        store.save(next)
    }
}

struct NotesRow: View {
    var note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: LeafySpacing.s) {
                if note.pinned {
                    Image(systemName: "pin.fill")
                        .font(.footnote)
                        .foregroundStyle(Color.lfAccent)
                        .accessibilityLabel("Pinned")
                }
                Text(note.title)
                    .font(.lfBody.weight(.semibold))
                    .foregroundStyle(Color.lfInk)
                    .lineLimit(2)
                Spacer(minLength: LeafySpacing.s)
                if note.source == .voice || note.source == .agent {
                    Image(systemName: "waveform")
                        .font(.footnote)
                        .foregroundStyle(Color.lfInkFaint)
                        .accessibilityLabel("Made by voice")
                }
            }
            if !note.body.isEmpty {
                Text(note.body)
                    .font(.lfCallout)
                    .foregroundStyle(Color.lfInkMuted)
                    .lineLimit(2)
            }
            Text(note.updatedAt, format: .dateTime.day().month(.abbreviated).hour().minute())
                .font(.footnote)
                .foregroundStyle(Color.lfInkFaint)
        }
        .padding(.vertical, LeafySpacing.xs)
        .frame(maxWidth: .infinity, minHeight: LeafySpacing.target, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the note")
    }
}

/// Note search and sharing helpers (pure, testable).
enum NotesSearch {
    static func filter(_ notes: [Note], query: String) -> [Note] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return notes }
        let direct = notes.filter { note in
            let haystack = "\(note.title)\n\(note.body)"
            return words.allSatisfy { haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
        guard direct.isEmpty else { return direct }
        let index = KnowledgeIndex(sources: KnowledgeSources.build(notes: notes))
        let ids = index.search(query, limit: 20, perSource: 1).map(\.source.id)
        let byId = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byId[$0] }
    }
}

enum NotesShare {
    static func text(for note: Note) -> String {
        note.body.isEmpty ? note.title : "\(note.title)\n\n\(note.body)"
    }
}
