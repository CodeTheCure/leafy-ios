import SwiftUI

/// Who answers when Leafy needs AI: Apple's on-device model (default), or Claude / Groq with your own key.
struct SettingsAIView: View {
    @Environment(AppSettings.self) private var settings
    @State private var refresh = 0

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                SettingsAIStatusRow(status: currentStatus)
            }
            .listRowBackground(Color.lfSurface1)

            Section {
                ForEach(AIProviderChoice.allCases) { choice in
                    SettingsChoiceRow(title: choice.title, detail: choice.detail, isSelected: settings.aiProvider == choice) {
                        settings.aiProvider = choice
                    }
                }
            } header: {
                Text("Who answers")
            } footer: {
                Text("Quick things like logging a symptom or setting a reminder work without AI.")
            }
            .listRowBackground(Color.lfSurface1)

            if settings.aiProvider == .claude {
                Section("Claude") {
                    Picker("Model", selection: $settings.claudeModel) {
                        ForEach(ClaudeModel.allCases) { Text($0.title).tag($0) }
                    }
                    SettingsKeyEditor(provider: .claude) { refresh += 1 }
                }
                .listRowBackground(Color.lfSurface1)
            }
            if settings.aiProvider == .groq {
                Section("Groq") {
                    Picker("Model", selection: $settings.groqModel) {
                        ForEach(GroqModel.allCases) { Text(SettingsAIView.title(for: $0)).tag($0) }
                    }
                    SettingsKeyEditor(provider: .groq) { refresh += 1 }
                }
                .listRowBackground(Color.lfSurface1)
            }

            if settings.aiProvider == .onDevice {
                CloudFallbackSection { refresh += 1 }
            }

            Section {
                Text(SettingsAIView.privacyNote(for: AIService.shared.activeProvider))
                    .font(.footnote)
                    .foregroundStyle(Color.lfInkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("What leaves your iPhone")
            }
            .listRowBackground(Color.lfSurface1)
        }
        .scrollContentBackground(.hidden)
        .leafyScreenBackground()
        .navigationTitle("AI")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Re-read whenever the provider or a key changes (`refresh` ties it to key edits).
    private var currentStatus: AIStatus {
        _ = refresh
        return AIService.shared.status
    }

    static func title(for model: GroqModel) -> String {
        switch model {
        case .gptOss120: return "GPT-OSS 120B (most capable)"
        case .gptOss20: return "GPT-OSS 20B (fastest)"
        case .llama70: return "Llama 3.3 70B"
        }
    }

    static func privacyNote(for provider: AIProviderChoice) -> String {
        switch provider {
        case .onDevice:
            return "Nothing. Apple's model runs on your iPhone, so your questions and notes stay here."
        case .claude:
            return "When Leafy needs AI, your question and the notes Leafy found for it are sent to Anthropic using your key. Speech is still turned into text on your iPhone."
        case .groq:
            return "When Leafy needs AI, your question and the notes Leafy found for it are sent to Groq using your key. Speech is still turned into text on your iPhone."
        }
    }
}

/// The current AI status in one line, with an icon that isn't colour alone.
struct SettingsAIStatusRow: View {
    var status: AIStatus

    var body: some View {
        HStack(alignment: .top, spacing: LeafySpacing.m) {
            Image(systemName: status.isReady ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(status.isReady ? Color.lfAccent : Color.lfWarn)
                .font(.title3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(status.isReady ? "Ready" : "Not ready yet")
                    .font(.lfBody.weight(.semibold))
                    .foregroundStyle(Color.lfInk)
                Text(status.message)
                    .font(.lfCallout)
                    .foregroundStyle(Color.lfInkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(minHeight: LeafySpacing.target)
        .accessibilityElement(children: .combine)
    }
}

/// A radio-style choice row (title, detail, checkmark), 44 pt+.
struct SettingsChoiceRow: View {
    var title: String
    var detail: String?
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: LeafySpacing.m) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.lfAccent : Color.lfInkFaint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.lfBody.weight(.medium)).foregroundStyle(Color.lfInk)
                    if let detail {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(Color.lfInkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: LeafySpacing.target)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

#Preview {
    NavigationStack { SettingsAIView() }.notesPreviewEnvironment()
}
