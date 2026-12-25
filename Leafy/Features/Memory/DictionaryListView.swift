import LeafyCore
import SwiftUI

/// Personal dictionary: words Leafy should spell your way, and what speech tends to mishear.
struct DictionaryListView: View {
    @Environment(LeafyStore.self) private var store
    @State private var editing: DictionaryEntry?
    @State private var isAdding = false
    @State private var pendingDelete: DictionaryEntry?

    var body: some View {
        List {
            Section {
                Text("When speech hears “ox ally platin”, Leafy writes “Oxaliplatin”. Add medicine names, people and places that matter to you.")
                    .font(.lfCallout)
                    .foregroundStyle(Color.lfInkMuted)
                    .listRowBackground(Color.clear)
            }
            if store.dictionary.isEmpty {
                Section {
                    EmptyStateView(pose: "reading", message: "No words yet.", actionTitle: "Add a word") { isAdding = true }
                        .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ForEach(store.dictionary) { entry in
                        Button { editing = entry } label: { DictionaryRow(entry: entry) }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.lfSurface1)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) { pendingDelete = entry } label: { Label("Delete", systemImage: "trash") }
                            }
                            .contextMenu {
                                Button(role: .destructive) { pendingDelete = entry } label: { Label("Delete", systemImage: "trash") }
                            }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .leafyScreenBackground()
        .navigationTitle("Personal dictionary")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { isAdding = true } label: {
                    Image(systemName: "plus").frame(minWidth: LeafySpacing.target, minHeight: LeafySpacing.target)
                }
                .accessibilityLabel("Add a word")
            }
        }
        .sheet(isPresented: $isAdding) { DictionaryEditorView(entry: nil).leafySheetRoot() }
        .sheet(item: $editing) { DictionaryEditorView(entry: $0).leafySheetRoot() }
        .confirmationDialog("Delete this word?", isPresented: deleteBinding, titleVisibility: .visible,
                            presenting: pendingDelete) { entry in
            Button("Delete “\(entry.term)”", role: .destructive) { store.delete(entry) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Leafy will stop correcting it. It's removed from your synced devices too.")
        }
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }
}

struct DictionaryRow: View {
    var entry: DictionaryEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.term).font(.lfBody.weight(.semibold)).foregroundStyle(Color.lfInk)
            if !entry.replaces.isEmpty {
                Text("Sounds like: \(entry.replaces.joined(separator: ", "))")
                    .font(.lfCallout)
                    .foregroundStyle(Color.lfInkMuted)
            }
            if !entry.note.isEmpty {
                Text(entry.note).font(.footnote).foregroundStyle(Color.lfInkFaint)
            }
        }
        .frame(maxWidth: .infinity, minHeight: LeafySpacing.target, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Edit")
    }
}

/// Add or edit a dictionary word with its "sounds like" mis-hearings and a note.
struct DictionaryEditorView: View {
    var entry: DictionaryEntry?

    @Environment(LeafyStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var term = ""
    @State private var replaces: [String] = []
    @State private var newReplace = ""
    @State private var note = ""
    @State private var hasLoaded = false

    private var canSave: Bool { !term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("The right spelling, like “Oxaliplatin”", text: $term)
                        .font(.lfBody)
                        .autocorrectionDisabled()
                        .accessibilityLabel("Word")
                } header: {
                    Text("Word")
                }
                .listRowBackground(Color.lfSurface1)

                Section {
                    ForEach(replaces, id: \.self) { phrase in
                        HStack {
                            Text(phrase).font(.lfBody)
                            Spacer()
                            Button { replaces = replaces.filter { $0 != phrase } } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(Color.lfDanger)
                                    .frame(width: LeafySpacing.target, height: LeafySpacing.target)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(phrase)")
                        }
                    }
                    HStack {
                        TextField("What speech hears, like “ox ally platin”", text: $newReplace)
                            .font(.lfBody)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .onSubmit(addReplace)
                            .accessibilityLabel("Sounds like")
                        Button(action: addReplace) {
                            Image(systemName: "plus.circle.fill")
                                .foregroundStyle(Color.lfAccent)
                                .frame(width: LeafySpacing.target, height: LeafySpacing.target)
                        }
                        .buttonStyle(.plain)
                        .disabled(newReplace.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityLabel("Add sounds like")
                    }
                } header: {
                    Text("Sounds like")
                } footer: {
                    Text("Add the ways speech gets it wrong. Leafy replaces them with the right word.")
                }
                .listRowBackground(Color.lfSurface1)

                Section {
                    TextField("Note, like “chemo drug”", text: $note, axis: .vertical)
                        .font(.lfBody)
                        .lineLimit(1...3)
                } header: {
                    Text("Note")
                }
                .listRowBackground(Color.lfSurface1)
            }
            .scrollContentBackground(.hidden)
            .leafyScreenBackground()
            .navigationTitle(entry == nil ? "New word" : "Edit word")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!canSave).fontWeight(.semibold)
                }
            }
            .onAppear(perform: load)
        }
        .presentationBackground(Color.lfBgRaised)
    }

    private func load() {
        guard !hasLoaded else { return }
        hasLoaded = true
        guard let entry else { return }
        term = entry.term
        replaces = entry.replaces
        note = entry.note
    }

    private func addReplace() {
        replaces = MemoryDictionaryEdits.adding(newReplace, to: replaces, term: term)
        newReplace = ""
    }

    private func save() {
        guard canSave else { return }
        let pendingReplaces = MemoryDictionaryEdits.adding(newReplace, to: replaces, term: term)
        var next = entry ?? DictionaryEntry(term: "", source: .manual)
        next.term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        next.replaces = pendingReplaces
        next.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard store.save(next) else { return }
        dismiss()
    }
}

/// Mis-hearing list edits: trimmed, no duplicates (case-insensitive), never the word itself.
enum MemoryDictionaryEdits {
    static func adding(_ phrase: String, to list: [String], term: String) -> [String] {
        let clean = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              clean.caseInsensitiveCompare(term.trimmingCharacters(in: .whitespacesAndNewlines)) != .orderedSame,
              !list.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) else { return list }
        return list + [clean]
    }
}

#Preview {
    NavigationStack { DictionaryListView() }.notesPreviewEnvironment()
}
