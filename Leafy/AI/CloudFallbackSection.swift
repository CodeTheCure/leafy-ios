import SwiftUI

/// Settings → AI: may Leafy use a saved cloud key when Apple Intelligence can't answer?
struct CloudFallbackSection: View {
    var onChange: () -> Void
    @State private var allowed = CloudConsent.provider()

    private var saved: [AIProviderChoice] {
        [AIProviderChoice.claude, .groq].filter { AIService.shared.apiKey(for: $0) != nil }
    }

    var body: some View {
        if !saved.isEmpty {
            Section {
                ForEach(saved) { choice in
                    Toggle("Use \(Self.name(choice)) when Apple Intelligence can't answer", isOn: binding(for: choice))
                        .frame(minHeight: LeafySpacing.target)
                }
            } header: {
                Text("Backup")
            } footer: {
                Text("When this is on, your question and the notes Leafy found for it may be sent to that company using your key.")
            }
            .listRowBackground(Color.lfSurface1)
        }
    }

    private static func name(_ choice: AIProviderChoice) -> String {
        choice == .claude ? "Claude" : "Groq"
    }

    private func binding(for choice: AIProviderChoice) -> Binding<Bool> {
        Binding {
            allowed == choice
        } set: { isOn in
            allowed = isOn ? choice : nil
            CloudConsent.set(allowed)
            onChange()
        }
    }
}
