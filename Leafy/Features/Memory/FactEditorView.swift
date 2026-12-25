import LeafyCore
import SwiftUI

/// Add or edit a fact: category, a short label, what to remember, pinned.
struct FactEditorView: View {
    var fact: Fact?

    @Environment(LeafyStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var category: FactCategory = .other
    @State private var label = ""
    @State private var value = ""
    @State private var pinned = false
    @State private var categoryChosen = false
    @State private var hasLoaded = false
    @State private var isConfirmingDelete = false

    private var canSave: Bool {
        !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Short name, like “Oncologist”", text: $label)
                        .font(.lfBody)
                        .accessibilityLabel("Short name")
                    TextField("What to remember, like “Dr. Rao at City Cancer Center”", text: $value, axis: .vertical)
                        .font(.lfBody)
                        .lineLimit(2...6)
                        .accessibilityLabel("What to remember")
                    HStack {
                        Spacer()
                        ChatDictationControl { words in value = ChatTextJoin.append(words, to: value) }
                    }
                    ChatDictationTranscript()
                }
                .listRowBackground(Color.lfSurface1)

                Section {
                    Picker("Category", selection: categoryBinding) {
                        ForEach(FactCategory.all, id: \.self) { category in
                            Text(category.label).tag(category)
                        }
                    }
                    Toggle("Pin", isOn: $pinned).tint(.lfAccentStrong)
                } footer: {
                    Text("Pinned facts are always shared with Leafy when you chat, so it never forgets them.")
                }
                .listRowBackground(Color.lfSurface1)

                if fact != nil {
                    Section {
                        Button("Delete fact", role: .destructive) { isConfirmingDelete = true }
                            .frame(minHeight: LeafySpacing.target)
                    }
                    .listRowBackground(Color.lfSurface1)
                }
            }
            .scrollContentBackground(.hidden)
            .leafyScreenBackground()
            .navigationTitle(fact == nil ? "New fact" : "Edit fact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!canSave).fontWeight(.semibold)
                }
            }
            .confirmationDialog("Delete this fact?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("Delete fact", role: .destructive) {
                    if let fact, !store.delete(fact) { return }
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
            .onAppear(perform: load)
            .onChange(of: label) { _, _ in guessCategory() }
            .onChange(of: value) { _, _ in guessCategory() }
        }
        .presentationBackground(Color.lfBgRaised)
    }

    private var categoryBinding: Binding<FactCategory> {
        Binding(get: { category }, set: {
            category = $0
            categoryChosen = true
        })
    }

    private func load() {
        guard !hasLoaded else { return }
        hasLoaded = true
        guard let fact else { return }
        category = FactCategory.all.contains(fact.category) ? fact.category : .other
        label = fact.label
        value = fact.value
        pinned = fact.pinned
        categoryChosen = true
    }

    /// New facts: suggest a category from the words until the person picks one.
    private func guessCategory() {
        guard !categoryChosen, fact == nil else { return }
        category = FactCategory.guess("\(label) \(value)")
    }

    private func save() {
        DictationTake.commit()
        guard canSave else { return }
        let now = Date()
        var next = fact ?? Fact(category: category, label: "", value: "", source: .manual, createdAt: now)
        next.category = category
        next.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        next.value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        next.pinned = pinned
        next.updatedAt = now
        guard store.save(next) else { return }
        dismiss()
    }
}

#Preview {
    FactEditorView(fact: nil).notesPreviewEnvironment()
}
