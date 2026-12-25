import LeafyCore
import SwiftUI

/// Settings tab: you, account & sync, AI, voice, Leafy, privacy, accessibility, about.
struct SettingsView: View {
    @Environment(LeafyStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(AppModel.self) private var model
    @State private var isEditingName = false
    @State private var nameDraft = ""

    private var sync: SyncService { .shared }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        nameDraft = store.displayName
                        isEditingName = true
                    } label: {
                        HStack(spacing: LeafySpacing.m) {
                            LeafyPixelImage(pose: "wave-hi", scale: 1.75)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(store.displayName.isEmpty ? "Add your name" : store.displayName)
                                    .font(.lfHeadline)
                                    .foregroundStyle(Color.lfInk)
                                Text("What Leafy calls you")
                                    .font(.footnote)
                                    .foregroundStyle(Color.lfInkMuted)
                            }
                            Spacer()
                            Image(systemName: "pencil").foregroundStyle(Color.lfInkFaint).accessibilityHidden(true)
                        }
                        .frame(minHeight: LeafySpacing.target)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(store.displayName.isEmpty ? "Add your name" : "Your name, \(store.displayName)")
                    .accessibilityHint("Edit what Leafy calls you")
                }
                .listRowBackground(Color.lfSurface1)

                Section {
                    NavigationLink { AccountSettingsView() } label: {
                        LeafyRow(systemImage: "arrow.triangle.2.circlepath", tint: .lfAccent, title: "Account & sync",
                                 subtitle: SettingsView.syncLine(sync.status))
                    }
                }
                .listRowBackground(Color.lfSurface1)

                Section {
                    NavigationLink { SettingsAIView() } label: {
                        LeafyRow(systemImage: "sparkles", title: "AI", subtitle: settings.aiProvider.title)
                    }
                    NavigationLink { SettingsVoiceView() } label: {
                        LeafyRow(systemImage: "waveform", title: "Voice",
                                 subtitle: "Waits \(SettingsVoiceView.seconds(settings.endOfSpeechSilence)) after you stop talking")
                    }
                    NavigationLink { SettingsLeafyView() } label: {
                        LeafyRow(systemImage: "leaf", title: "Leafy", subtitle: "Size and moods")
                    }
                }
                .listRowBackground(Color.lfSurface1)

                Section {
                    NavigationLink { SettingsPrivacyView() } label: {
                        LeafyRow(systemImage: "hand.raised", title: "Privacy", subtitle: "History, export, delete")
                    }
                    NavigationLink { SettingsAccessibilityView() } label: {
                        LeafyRow(systemImage: "accessibility", title: "Accessibility", subtitle: "Text size, calm mode, theme")
                    }
                    NavigationLink { SettingsAboutView() } label: {
                        LeafyRow(systemImage: "info.circle", title: "About", subtitle: "Version \(SettingsAboutView.version)")
                    }
                } footer: {
                    NotADoctorFooter().padding(.top, LeafySpacing.l)
                }
                .listRowBackground(Color.lfSurface1)
            }
            .scrollContentBackground(.hidden)
            .leafyScreenBackground()
            .navigationTitle("Settings")
            .alert("Your name", isPresented: $isEditingName) {
                TextField("Name", text: $nameDraft)
                    .textContentType(.givenName)
                Button("Cancel", role: .cancel) {}
                Button("Save") { store.setName(nameDraft) }
            } message: {
                Text("Leafy uses it to greet you.")
            }
        }
        // A new stack on each Settings link, so it opens at the top.
        .id(model.settingsResetCount)
    }

    /// One line about sync, in plain words.
    static func syncLine(_ status: SyncService.Status, now: Date = Date()) -> String {
        switch status {
        case .notConfigured: return "Off. Everything stays on this iPhone."
        case .signedOut: return "Not signed in. Everything stays on this iPhone."
        case .needsRecoveryKey: return "Enter your recovery key to finish setting up."
        case .needsAccountChoice: return "Choose what to sync."
        case .needsKeyConfirmation: return "Save your recovery key to start syncing."
        case .idle(let lastSync):
            guard let lastSync else { return "Signed in" }
            return "Synced \(lastSync.formatted(.relative(presentation: .named, unitsStyle: .wide)))"
        case .syncing: return "Syncing…"
        case .error(let message): return message
        }
    }
}

#Preview {
    SettingsView().notesPreviewEnvironment()
}
