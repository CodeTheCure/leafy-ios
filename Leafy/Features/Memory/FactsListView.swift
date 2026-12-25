import LeafyCore
import SwiftUI

/// Facts grouped by category (same categories and labels as the Mac).
struct FactsListView: View {
    @Environment(LeafyStore.self) private var store
    @State private var query = ""
    @State private var editing: Fact?
    @State private var isAdding = false
    @State private var pendingDelete: Fact?

    var body: some View {
        let groups = MemoryFactGroups.group(store.facts, query: query)
        List {
            if store.facts.isEmpty {
                Section {
                    EmptyStateView(pose: "think-idea",
                                   message: "Facts are things Leafy should remember, like your oncologist's name or which day is chemo day.",
                                   actionTitle: "Add a fact") { isAdding = true }
                        .listRowBackground(Color.clear)
                }
            } else if groups.isEmpty {
                Section {
                    Text("No facts match “\(query)”.").font(.lfBody).foregroundStyle(Color.lfInkMuted)
                        .listRowBackground(Color.clear)
                }
            }
            ForEach(groups, id: \.category) { group in
                Section {
                    ForEach(group.facts) { fact in
                        Button { editing = fact } label: { FactRow(fact: fact) }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.lfSurface1)
                            .swipeActions(edge: .leading) {
                                Button { togglePin(fact) } label: {
                                    Label(fact.pinned ? "Unpin" : "Pin", systemImage: fact.pinned ? "pin.slash" : "pin")
                                }
                                .tint(.lfAccentStrong)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) { pendingDelete = fact } label: { Label("Delete", systemImage: "trash") }
                            }
                            .contextMenu {
                                Button { togglePin(fact) } label: {
                                    Label(fact.pinned ? "Unpin" : "Pin", systemImage: fact.pinned ? "pin.slash" : "pin")
                                }
                                Button(role: .destructive) { pendingDelete = fact } label: { Label("Delete", systemImage: "trash") }
                            }
                    }
                } header: {
                    Text(group.category.label).accessibilityAddTraits(.isHeader)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .leafyScreenBackground()
        .searchable(text: $query, prompt: "Search facts")
        .navigationTitle("Facts")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { isAdding = true } label: {
                    Image(systemName: "plus").frame(minWidth: LeafySpacing.target, minHeight: LeafySpacing.target)
                }
                .accessibilityLabel("Add a fact")
            }
        }
        .sheet(isPresented: $isAdding) { FactEditorView(fact: nil).leafySheetRoot() }
        .sheet(item: $editing) { FactEditorView(fact: $0).leafySheetRoot() }
        .confirmationDialog("Delete this fact?", isPresented: deleteBinding, titleVisibility: .visible,
                            presenting: pendingDelete) { fact in
            Button("Delete “\(fact.label)”", role: .destructive) { store.delete(fact) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Leafy will stop using it. It's removed from your synced devices too.")
        }
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private func togglePin(_ fact: Fact) {
        var next = fact
        next.pinned.toggle()
        next.updatedAt = Date()
        store.save(next)
    }
}

struct FactRow: View {
    var fact: Fact

    var body: some View {
        HStack(alignment: .top, spacing: LeafySpacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: LeafySpacing.xs) {
                    if fact.pinned {
                        Image(systemName: "pin.fill").font(.footnote).foregroundStyle(Color.lfAccent).accessibilityLabel("Pinned")
                    }
                    Text(fact.label).font(.lfBody.weight(.semibold)).foregroundStyle(Color.lfInk)
                }
                Text(fact.value)
                    .font(.lfCallout)
                    .foregroundStyle(Color.lfInkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: LeafySpacing.target, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Facts grouped in `FactCategory.all` order (unknown categories under "Other"), pinned first,
/// then most recently changed. Pure, so it can be tested.
enum MemoryFactGroups {
    struct CategoryGroup: Equatable {
        var category: FactCategory
        var facts: [Fact]
    }

    static func group(_ facts: [Fact], query: String = "") -> [CategoryGroup] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = needle.isEmpty ? facts : facts.filter {
            "\($0.label)\n\($0.value)\n\($0.category.label)".range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        let known = Set(FactCategory.all)
        let buckets = Dictionary(grouping: matching) { known.contains($0.category) ? $0.category : FactCategory.other }
        return FactCategory.all.compactMap { category in
            guard let items = buckets[category], !items.isEmpty else { return nil }
            return CategoryGroup(category: category, facts: sorted(items))
        }
    }

    static func sorted(_ facts: [Fact]) -> [Fact] {
        facts.sorted { ($0.pinned ? 1 : 0, $0.updatedAt) > ($1.pinned ? 1 : 0, $1.updatedAt) }
    }
}

#Preview {
    NavigationStack { FactsListView() }.notesPreviewEnvironment()
}
