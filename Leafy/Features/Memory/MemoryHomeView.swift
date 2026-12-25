import LeafyCore
import SwiftUI

/// Memory: what Leafy knows about you — facts, your personal dictionary and your documents.
struct MemoryHomeView: View {
    var onOpen: (NotesRoute) -> Void

    @Environment(LeafyStore.self) private var store

    var body: some View {
        List {
            Section {
                Text("Leafy uses these to answer your questions and to spell your words right. Everything here is read on your iPhone.")
                    .font(.lfCallout)
                    .foregroundStyle(Color.lfInkMuted)
                    .listRowBackground(Color.clear)
            }
            Section {
                link(.facts, icon: "lightbulb", title: "Facts", count: store.facts.count,
                     detail: "Things to remember about you, like your care team or chemo days")
                link(.dictionary, icon: "character.book.closed", title: "Personal dictionary", count: store.dictionary.count,
                     detail: "Words Leafy should spell your way")
                link(.documents, icon: "doc.text", title: "Documents", count: store.documents.count,
                     detail: "Care sheets, letters and scans Leafy can search")
            }
            let pinned = store.facts.filter(\.pinned)
            if !pinned.isEmpty {
                Section("Pinned facts") {
                    ForEach(pinned) { fact in
                        FactRow(fact: fact).listRowBackground(Color.lfSurface1)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func link(_ route: NotesRoute, icon: String, title: String, count: Int, detail: String) -> some View {
        Button { onOpen(route) } label: {
            LeafyRow(systemImage: icon, tint: .lfAccent, title: title, subtitle: detail) {
                HStack(spacing: LeafySpacing.xs) {
                    Text("\(count)").font(.lfCallout).monospacedDigit().foregroundStyle(Color.lfInkMuted)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.lfInkFaint)
                }
            }
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.lfSurface1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(count)")
        .accessibilityHint(detail)
    }
}

#Preview {
    NavigationStack { MemoryHomeView(onOpen: { _ in }) }.notesPreviewEnvironment()
}
