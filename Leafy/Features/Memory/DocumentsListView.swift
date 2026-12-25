import LeafyCore
import SwiftUI
import UniformTypeIdentifiers

/// Documents Leafy can search: imported files and camera scans, read on this iPhone.
struct DocumentsListView: View {
    var onOpen: (String) -> Void
    /// Opens the file picker straight away ("Add a document").
    var startsImporting = false

    @Environment(LeafyStore.self) private var store
    @State private var isImporting = false
    @State private var hasStartedImport = false
    @State private var isScanning = false
    @State private var isWorking = false
    @State private var workLabel = ""
    @State private var problems: [String] = []
    @State private var scannedText: String?
    @State private var pendingDelete: LeafyDocument?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: LeafySpacing.m) {
                    Text("Import care sheets and letters, or scan paper with the camera. Read on your iPhone.")
                        .font(.lfCallout)
                        .foregroundStyle(Color.lfInkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: LeafySpacing.s) {
                        Button { isImporting = true } label: { Label("Import a file", systemImage: "doc.badge.plus") }
                            .buttonStyle(.leafy(.ghost))
                        Button { isScanning = true } label: { Label("Scan paper", systemImage: "doc.viewfinder") }
                            .buttonStyle(.leafy(.ghost))
                            .disabled(!MemoryDocumentScannerView.isSupported)
                    }
                    if !MemoryDocumentScannerView.isSupported {
                        Text("Scanning needs a camera. It isn't available on this device.")
                            .font(.footnote)
                            .foregroundStyle(Color.lfInkFaint)
                    }
                }
                .listRowBackground(Color.clear)
                .disabled(isWorking)
            }
            if store.documents.isEmpty {
                Section {
                    EmptyStateView(pose: "reading", message: "No documents yet.")
                        .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ForEach(store.documents) { document in
                        Button { onOpen(document.id) } label: { DocumentRow(document: document) }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.lfSurface1)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) { pendingDelete = document } label: { Label("Delete", systemImage: "trash") }
                            }
                            .contextMenu {
                                Button(role: .destructive) { pendingDelete = document } label: { Label("Delete", systemImage: "trash") }
                            }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .leafyScreenBackground()
        .navigationTitle("Documents")
        .task {
            guard startsImporting, !hasStartedImport else { return }
            hasStartedImport = true
            isImporting = true
        }
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if isWorking { MemoryWorkingOverlay(label: workLabel) }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: MemoryDocumentTypes.importable,
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): importFiles(urls)
            case .failure(let error): problems = [error.localizedDescription]
            }
        }
        .fullScreenCover(isPresented: $isScanning) {
            MemoryDocumentScannerView(onFinish: { pages in
                isScanning = false
                recognize(pages)
            }, onCancel: {
                isScanning = false
            }, onError: { error in
                isScanning = false
                problems = ["The camera stopped: \(error.localizedDescription)"]
            })
            .ignoresSafeArea()
        }
        .sheet(isPresented: Binding(get: { scannedText != nil }, set: { if !$0 { scannedText = nil } })) {
            MemoryNameScanSheet(text: scannedText ?? "") { name in
                saveScan(name: name)
            }
            .leafySheetRoot()
        }
        .alert("Some files weren't added", isPresented: Binding(get: { !problems.isEmpty }, set: { if !$0 { problems = [] } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problems.joined(separator: "\n\n"))
        }
        .confirmationDialog("Delete this document?", isPresented: deleteBinding, titleVisibility: .visible,
                            presenting: pendingDelete) { document in
            Button("Delete “\(document.name)”", role: .destructive) { store.delete(document) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Leafy won't search it any more. It's removed from your synced devices too.")
        }
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        isWorking = true
        workLabel = urls.count == 1 ? "Reading \(urls[0].lastPathComponent)…" : "Reading \(urls.count) files…"
        Task {
            let outcomes = await MemoryDocumentImport.read(urls)
            var added: [LeafyDocument] = []
            var failures: [String] = []
            for outcome in outcomes {
                switch outcome {
                case .success(let document): added.append(document)
                case .failure(let message): failures.append(message)
                }
            }
            let isSaved = store.saveAll(added)
            isWorking = false
            problems = failures
            if isSaved, !added.isEmpty {
                AppModel.shared.show(added.count == 1 ? "Added “\(added[0].name)”." : "Added \(added.count) documents.", kind: .success)
            }
        }
    }

    private func recognize(_ pages: [UIImage]) {
        guard !pages.isEmpty else { return }
        isWorking = true
        workLabel = pages.count == 1 ? "Reading the page…" : "Reading \(pages.count) pages…"
        Task {
            do {
                scannedText = try await MemoryOCR.recognize(pages)
            } catch {
                problems = [(error as? LocalizedError)?.errorDescription ?? "Leafy couldn't read that scan. Try again."]
            }
            isWorking = false
        }
    }

    private func saveScan(name: String) -> Bool {
        guard let text = scannedText else { return false }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let document = LeafyDocument(name: clean.isEmpty ? MemoryOCR.defaultName() : clean, kind: .text, text: text)
        guard store.save(document) else { return false }
        scannedText = nil
        AppModel.shared.show("Saved “\(document.name)”.", kind: .success)
        return true
    }
}

struct DocumentRow: View {
    var document: LeafyDocument

    var body: some View {
        HStack(alignment: .top, spacing: LeafySpacing.m) {
            IconChip(systemName: MemoryDocumentTypes.icon(for: document.kind), tint: .lfAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text(document.name)
                    .font(.lfBody.weight(.semibold))
                    .foregroundStyle(Color.lfInk)
                    .lineLimit(2)
                Text("\(MemoryDocumentTypes.label(for: document.kind)) · \(MemoryDocumentSize.words(document.text)) · \(document.createdAt.formatted(.dateTime.day().month(.abbreviated).year()))")
                    .font(.footnote)
                    .foregroundStyle(Color.lfInkMuted)
                if MemoryDocumentSize.isTooLargeToSync(document) {
                    Label("Stays on this iPhone (too large to sync)", systemImage: "iphone")
                        .font(.footnote)
                        .foregroundStyle(Color.lfWarn)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: LeafySpacing.target, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the document")
    }
}

/// A calm "working" card over the list while files are read.
struct MemoryWorkingOverlay: View {
    var label: String

    var body: some View {
        VStack(spacing: LeafySpacing.m) {
            LeafySpriteView(mood: .searching, scale: 3)
            Text(label).font(.lfBody).foregroundStyle(Color.lfInk).multilineTextAlignment(.center)
            ProgressView().tint(Color.lfAccent)
        }
        .padding(LeafySpacing.xl)
        .background(Color.lfSurface2, in: RoundedRectangle(cornerRadius: LeafyRadius.panel, style: .continuous))
        .padding(LeafySpacing.xl)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Name a scan before saving, with a preview of the words Leafy read.
struct MemoryNameScanSheet: View {
    var text: String
    /// Returns false when the scan could not be saved, so it stays on screen.
    var onSave: (String) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var name = MemoryOCR.defaultName()

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Name", text: $name).font(.lfBody)
                }
                .listRowBackground(Color.lfSurface1)
                Section {
                    Text(String(text.prefix(1_200)) + (text.count > 1_200 ? "…" : ""))
                        .font(.lfCallout)
                        .foregroundStyle(Color.lfInkMuted)
                        .textSelection(.enabled)
                } header: {
                    Text("What Leafy read")
                } footer: {
                    Text("Read on your iPhone. Check the words — scans aren't always perfect.")
                }
                .listRowBackground(Color.lfSurface1)
            }
            .scrollContentBackground(.hidden)
            .leafyScreenBackground()
            .navigationTitle("Save scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Discard") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if onSave(name) { dismiss() }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationBackground(Color.lfBgRaised)
        .interactiveDismissDisabled()
    }
}

/// Reads picked files into documents off the main thread.
enum MemoryDocumentImport {
    enum Outcome {
        case success(LeafyDocument)
        case failure(String)
    }

    static func read(_ urls: [URL]) async -> [Outcome] {
        await Task.detached(priority: .userInitiated) {
            urls.map(MemoryDocumentImport.readOne)
        }.value
    }

    static func readOne(_ url: URL) -> Outcome {
        let name = url.lastPathComponent
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let result = try MemoryTextExtractor.extract(data: data, fileName: name)
            return .success(LeafyDocument(name: MemoryTextExtractor.displayName(for: name), kind: result.kind, text: result.text))
        } catch let error as MemoryImportError {
            return .failure(error.errorDescription ?? "Leafy can't read “\(name)”.")
        } catch {
            return .failure("Leafy couldn't open “\(name)”. \(error.localizedDescription)")
        }
    }
}

enum MemoryDocumentTypes {
    static var importable: [UTType] {
        var types: [UTType] = [.plainText, .utf8PlainText, .text, .rtf, .html, .commaSeparatedText, .tabSeparatedText, .pdf]
        for identifier in ["net.daringfireball.markdown", "org.openxmlformats.wordprocessingml.document"] {
            if let type = UTType(identifier) { types.append(type) }
        }
        for ext in ["md", "markdown", "docx"] {
            if let type = UTType(filenameExtension: ext), !types.contains(type) { types.append(type) }
        }
        return types
    }

    static func icon(for kind: DocumentKind) -> String {
        switch kind {
        case .pdf: return "doc.richtext"
        case .csv: return "tablecells"
        case .html: return "globe"
        case .markdown: return "text.alignleft"
        default: return "doc.text"
        }
    }

    static func label(for kind: DocumentKind) -> String {
        switch kind {
        case .pdf: return "PDF"
        case .csv: return "Table"
        case .html: return "Web page"
        case .markdown: return "Markdown"
        case .rtf: return "Rich text"
        case .docx: return "Word"
        default: return "Text"
        }
    }
}

enum MemoryDocumentSize {
    /// Cheap check first; only near the limit do we measure the encoded record exactly.
    static func isTooLargeToSync(_ document: LeafyDocument) -> Bool {
        let approximate = document.text.utf8.count
        if approximate < RecordCodec.maxSyncedBytes * 2 / 3 { return false }
        if approximate > RecordCodec.maxSyncedBytes { return true }
        let encoded = (try? RecordCodec.encode(document, preserving: nil).count) ?? approximate
        return encoded > RecordCodec.maxSyncedBytes
    }

    /// Above this many bytes the word count is estimated, so long lists stay quick.
    static let exactWordCountLimit = 100_000

    static func words(_ text: String) -> String {
        let bytes = text.utf8.count
        if bytes > exactWordCountLimit { return "about \((bytes / 6).formatted()) words" }
        let count = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        return count == 1 ? "1 word" : "\(count.formatted()) words"
    }
}

#Preview {
    NavigationStack { DocumentsListView(onOpen: { _ in }) }.notesPreviewEnvironment()
}
