import LeafyCore
import SwiftUI

/// History, retention, export and "delete everything", with a privacy summary that matches the code.
struct SettingsPrivacyView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LeafyStore.self) private var store
    @State private var export: SettingsExportFile?
    @State private var exportError: String?
    @State private var isConfirmingDelete = false
    @State private var isConfirmingDeleteAgain = false

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Toggle("Keep history", isOn: $settings.historyEnabled).tint(.lfAccentStrong)
                Picker("Keep it for", selection: $settings.historyRetentionDays) {
                    ForEach(SettingsPrivacyView.retentionChoices, id: \.days) { choice in
                        Text(choice.title).tag(choice.days)
                    }
                }
                .disabled(!settings.historyEnabled)
            } header: {
                Text("History")
            } footer: {
                Text("History is what you said to Leafy and what it did. Leafy uses it to answer “what did I say about…”. Older items are removed when you open the app.")
            }
            .listRowBackground(Color.lfSurface1)

            Section {
                Button(action: makeExport) {
                    Label("Export my data", systemImage: "square.and.arrow.up").frame(minHeight: LeafySpacing.target)
                }
            } header: {
                Text("Your data")
            } footer: {
                Text("A JSON file with your notes, journal, chats, facts and documents. AI keys aren't included.")
            }
            .listRowBackground(Color.lfSurface1)

            Section {
                ForEach(SettingsPrivacyView.summary, id: \.title) { item in
                    HStack(alignment: .top, spacing: LeafySpacing.m) {
                        IconChip(systemName: item.icon, tint: .lfAccent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.lfBody.weight(.semibold)).foregroundStyle(Color.lfInk)
                            Text(item.detail)
                                .font(.lfCallout)
                                .foregroundStyle(Color.lfInkMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, LeafySpacing.xs)
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("How Leafy keeps things private")
            }
            .listRowBackground(Color.lfSurface1)

            LockScreenNamesSection()

            Section {
                Button(role: .destructive) { isConfirmingDelete = true } label: {
                    Label("Delete everything on this iPhone", systemImage: "trash")
                        .foregroundStyle(Color.lfDanger)
                        .frame(minHeight: LeafySpacing.target)
                }
            } footer: {
                Text("Signs you out and removes your data, settings and keys from this iPhone. Copies already synced to your account or other devices aren't deleted. To delete those, use Delete my account in Account & sync.")
            }
            .listRowBackground(Color.lfSurface1)
        }
        .scrollContentBackground(.hidden)
        .leafyScreenBackground()
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $export, onDismiss: SettingsExport.removeOldExports) { file in SettingsExportSheet(file: file) }
        .alert("Export didn't work", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportError ?? "")
        }
        .confirmationDialog("Delete everything on this iPhone?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Continue", role: .destructive) { isConfirmingDeleteAgain = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes your notes, journal, chats, facts, documents, settings and AI keys from this iPhone. It doesn't delete copies already synced to your account or your other devices. Export your data first if you want a copy.")
        }
        .alert("Are you sure?", isPresented: $isConfirmingDeleteAgain) {
            Button("Delete everything", role: .destructive, action: deleteEverything)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can't be undone. Leafy will start fresh, like the first time you opened it.")
        }
    }

    struct RetentionChoice {
        var days: Int
        var title: String
    }

    static let retentionChoices = [
        RetentionChoice(days: 7, title: "7 days"), RetentionChoice(days: 30, title: "30 days"),
        RetentionChoice(days: 90, title: "90 days"), RetentionChoice(days: 365, title: "1 year"),
        RetentionChoice(days: 0, title: "Forever"),
    ]

    struct SummaryItem {
        var icon: String
        var title: String
        var detail: String
    }

    static let summary = [
        SummaryItem(icon: "waveform", title: "Speech stays on your iPhone",
                    detail: "Leafy turns your voice into text on this iPhone, and the audio stays here."),
        SummaryItem(icon: "iphone", title: "On-device AI by default",
                    detail: "Apple's model runs on your iPhone. If you choose Claude or Groq, your question and the notes Leafy found are sent to that company with your own key."),
        SummaryItem(icon: "lock", title: "Sync is end-to-end encrypted",
                    detail: "Sync is optional. Your data is locked with a key only your devices have, so the sync server can't read it."),
        SummaryItem(icon: "key", title: "Keys stay in the Keychain",
                    detail: "AI keys and the sync key are kept in this iPhone's Keychain and don't move to other devices on their own."),
        SummaryItem(icon: "doc.viewfinder", title: "Documents are read here",
                    detail: "Imported files and camera scans are read on your iPhone."),
    ]

    private func makeExport() {
        do {
            export = try SettingsExport.write(store: store)
        } catch {
            exportError = "Leafy couldn't create the export file. Check that your iPhone has free space, then try again."
        }
    }

    /// Lets the confirmation alert finish closing before onboarding is presented again.
    static let afterAlertDelay: Duration = .milliseconds(500)

    private func deleteEverything() {
        Task { @MainActor in
            try? await Task.sleep(for: Self.afterAlertDelay)
            await SettingsErase.everything(store: store, sync: SyncService.shared)
        }
    }
}

/// "Delete everything on this iPhone", in order: stop sync first so nothing comes back or is sent.
enum SettingsErase {
    @MainActor
    static func everything(store: LeafyStore, sync: SyncService) async {
        await sync.signOut(forgetDevice: true)
        SettingsExport.removeOldExports()
        guard store.wipeLocal() else { return }
        sync.forgetDataOwner()
        LeafySurfaces.clear()
        KeychainStore.removeAll()
        AppSettings.shared.resetAll()
    }
}

struct SettingsExportFile: Identifiable {
    var url: URL
    var id: String { url.path }
}

/// Writes the export JSON to a temporary file named "Leafy export YYYY-MM-DD.json".
enum SettingsExport {
    static let folderName = "LeafyExports"

    static func fileName(now: Date = Date(), calendar: Calendar = .current) -> String {
        "Leafy export \(LeafyDates.day(now, calendar: calendar)).json"
    }

    @MainActor
    static func write(store: LeafyStore, now: Date = Date()) throws -> SettingsExportFile {
        let data = try store.exportJSON(now: now)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(fileName(now: now))
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return SettingsExportFile(url: url)
    }

    static func removeOldExports() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(folderName, isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
    }
}

struct SettingsExportSheet: View {
    var file: SettingsExportFile
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: LeafySpacing.l) {
                LeafyCard {
                    Label(file.url.lastPathComponent, systemImage: "doc.text").font(.lfBody.weight(.semibold))
                    Text("This file isn't encrypted. Keep it somewhere safe, like your Files app or a computer you trust.")
                        .font(.lfCallout)
                        .foregroundStyle(Color.lfInkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ShareLink(item: file.url) {
                    Label("Save or share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.leafyPrimary)
                Spacer()
            }
            .padding(LeafySpacing.l)
            .leafyScreenBackground()
            .navigationTitle("Export ready")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
        .presentationBackground(Color.lfBgRaised)
    }
}

#Preview {
    NavigationStack { SettingsPrivacyView() }.notesPreviewEnvironment()
}
