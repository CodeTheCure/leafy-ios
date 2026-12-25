import LeafyCore
import SwiftUI

/// A document's text, selectable, with search that shows only the matching paragraphs.
struct DocumentDetailView: View {
    let documentId: String

    @Environment(LeafyStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var isRenaming = false
    @State private var renameText = ""
    @State private var isConfirmingDelete = false

    private var document: LeafyDocument? { store.item(LeafyDocument.self, id: documentId) }

    var body: some View {
        Group {
            if let document {
                content(document)
            } else {
                EmptyStateView(pose: "think-no-idea-yet", message: "This document is no longer on this iPhone.")
            }
        }
        .leafyScreenBackground()
        .navigationTitle(document?.name ?? "Document")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search this document")
        .toolbar {
            if let document {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            renameText = document.name
                            isRenaming = true
                        } label: { Label("Rename", systemImage: "pencil") }
                        ShareLink(item: document.text, subject: Text(document.name)) {
                            Label("Share text", systemImage: "square.and.arrow.up")
                        }
                        Button(role: .destructive) { isConfirmingDelete = true } label: {
                            Label("Delete document", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .frame(minWidth: LeafySpacing.target, minHeight: LeafySpacing.target)
                    }
                    .accessibilityLabel("Document options")
                }
            }
        }
        .alert("Rename document", isPresented: $isRenaming) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save", action: rename)
        }
        .confirmationDialog("Delete this document?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete document", role: .destructive) {
                if store.delete(LeafyDocument.self, id: documentId) { dismiss() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leafy won't search it any more. It's removed from your synced devices too.")
        }
    }

    private func content(_ document: LeafyDocument) -> some View {
        let paragraphs = MemoryDocumentText.paragraphs(document.text)
        let matches = MemoryDocumentText.matching(paragraphs, query: query)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: LeafySpacing.m) {
                header(document)
                if !query.isEmpty {
                    Text(matches.isEmpty ? "No matches for “\(query)”." : (matches.count == 1 ? "1 matching paragraph" : "\(matches.count) matching paragraphs"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.lfInkMuted)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                ForEach(matches, id: \.offset) { paragraph in
                    Text(MemoryDocumentText.highlighted(paragraph.text, query: query))
                        .font(.lfBody)
                        .foregroundStyle(Color.lfInk)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(query.isEmpty ? 0 : LeafySpacing.m)
                        .background(query.isEmpty ? Color.clear : Color.lfSurface1,
                                    in: RoundedRectangle(cornerRadius: LeafyRadius.control, style: .continuous))
                }
            }
            .padding(LeafySpacing.l)
        }
    }

    private func header(_ document: LeafyDocument) -> some View {
        VStack(alignment: .leading, spacing: LeafySpacing.xs) {
            Text(document.name).font(.lfTitle).foregroundStyle(Color.lfInk).accessibilityAddTraits(.isHeader)
            Text("\(MemoryDocumentTypes.label(for: document.kind)) · \(MemoryDocumentSize.words(document.text)) · added \(document.createdAt.formatted(.dateTime.day().month(.abbreviated).year()))")
                .font(.footnote)
                .foregroundStyle(Color.lfInkMuted)
            Label(MemoryDocumentSize.isTooLargeToSync(document) ? "Stays on this iPhone (too large to sync)" : "Read on your iPhone",
                  systemImage: "iphone")
                .font(.footnote)
                .foregroundStyle(MemoryDocumentSize.isTooLargeToSync(document) ? Color.lfWarn : Color.lfInkFaint)
        }
        .padding(.bottom, LeafySpacing.s)
    }

    private func rename() {
        guard var next = document else { return }
        let clean = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != next.name else { return }
        next.name = clean
        store.save(next)
    }
}

/// Paragraph splitting, matching and highlighting for long documents (pure, testable).
enum MemoryDocumentText {
    struct Paragraph: Equatable {
        var offset: Int
        var text: String
    }

    /// Paragraphs split on blank lines; very long ones are cut so each stays quick to render.
    static func paragraphs(_ text: String, maxChars: Int = 2_000) -> [Paragraph] {
        let blocks = text.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var result: [Paragraph] = []
        for block in blocks {
            var rest = Substring(block)
            while rest.count > maxChars {
                let end = rest.index(rest.startIndex, offsetBy: maxChars)
                let boundary = rest[..<end].lastIndex(where: { $0 == "\n" || $0 == " " })
                let cut = boundary.flatMap { $0 > rest.startIndex ? $0 : nil } ?? end
                result.append(Paragraph(offset: result.count, text: String(rest[..<cut])))
                rest = rest[cut...].drop(while: { $0 == " " || $0 == "\n" })
            }
            if !rest.isEmpty { result.append(Paragraph(offset: result.count, text: String(rest))) }
        }
        return result
    }

    static func matching(_ paragraphs: [Paragraph], query: String) -> [Paragraph] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return paragraphs }
        return paragraphs.filter { $0.text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    static func highlighted(_ text: String, query: String) -> AttributedString {
        var attributed = AttributedString(text)
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return attributed }
        var searchStart = text.startIndex
        while let range = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: searchStart..<text.endIndex) {
            if let lower = AttributedString.Index(range.lowerBound, within: attributed),
               let upper = AttributedString.Index(range.upperBound, within: attributed) {
                attributed[lower..<upper].backgroundColor = .lfAccentSoft
                attributed[lower..<upper].foregroundColor = .lfAccent
                attributed[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
            }
            searchStart = range.upperBound
        }
        return attributed
    }
}

#Preview {
    let store = NotesPreview.store()
    return NavigationStack { DocumentDetailView(documentId: store.documents.first?.id ?? "") }
        .notesPreviewEnvironment(store)
}
