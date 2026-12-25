import SwiftUI

/// Enter, replace or remove an AI provider key. Keys live only in this iPhone's Keychain (and in
/// your encrypted sync, only if you turned on "Use my AI keys on my other devices").
struct SettingsKeyEditor: View {
    var provider: AIProviderChoice
    var onChange: () -> Void = {}

    @State private var storedKey: String?
    @State private var entry = ""
    @State private var isReplacing = false
    @State private var isConfirmingRemove = false
    @State private var message: String?
    @State private var hasLoaded = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.m) {
            if let storedKey, !isReplacing {
                HStack {
                    Label {
                        Text("Key saved: \(SettingsKeyRules.masked(storedKey))").monospacedDigit()
                    } icon: {
                        Image(systemName: "key.fill").foregroundStyle(Color.lfAccent)
                    }
                    .font(.lfBody)
                    .accessibilityLabel("\(provider.title) key saved, ending in \(String(storedKey.suffix(4)))")
                    Spacer()
                }
                HStack(spacing: LeafySpacing.s) {
                    Button("Replace key") {
                        isReplacing = true
                        isFocused = true
                    }
                    .buttonStyle(.leafy(.ghost, fullWidth: false))
                    Button("Remove key") { isConfirmingRemove = true }
                        .buttonStyle(.leafy(.danger, fullWidth: false))
                }
            } else {
                SecureField(SettingsKeyRules.placeholder(for: provider), text: $entry)
                    .font(.lfBody)
                    .textContentType(.password)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($isFocused)
                    .padding(.horizontal, LeafySpacing.m)
                    .frame(minHeight: LeafySpacing.target)
                    .background(Color.lfSurface2, in: RoundedRectangle(cornerRadius: LeafyRadius.control, style: .continuous))
                    .onSubmit(save)
                    .accessibilityLabel("\(provider.title) API key")
                HStack(spacing: LeafySpacing.s) {
                    Button("Save key", action: save)
                        .buttonStyle(.leafy(.accent, fullWidth: false))
                        .disabled(entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if isReplacing {
                        Button("Cancel") {
                            isReplacing = false
                            entry = ""
                        }
                        .buttonStyle(.leafy(.ghost, fullWidth: false))
                    }
                }
            }
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Color.lfWarn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Your key stays in this iPhone's Keychain. \(SettingsKeyRules.whereToGet(provider))")
                .font(.footnote)
                .foregroundStyle(Color.lfInkFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, LeafySpacing.xs)
        .onAppear(perform: load)
        .confirmationDialog("Remove your \(provider.title) key?", isPresented: $isConfirmingRemove, titleVisibility: .visible) {
            Button("Remove key", role: .destructive, action: remove)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(AppSettings.shared.syncAIKeys
                 ? "Leafy won't be able to use \(provider.title) until you add a key again. You share keys, so it's removed from your other devices too."
                 : "Leafy won't be able to use \(provider.title) on this iPhone until you add a key again.")
        }
    }

    private var account: String? { provider.providerId.map(KeychainStore.Key.provider) }

    private func load() {
        guard !hasLoaded, let account else { return }
        hasLoaded = true
        storedKey = KeychainStore.string(account)
    }

    private func save() {
        guard let account else { return }
        switch SettingsKeyRules.validate(entry, provider: provider) {
        case .failure(let problem):
            message = problem.message
        case .success(let check):
            do {
                try KeychainStore.set(check.key, for: account)
                storedKey = check.key
                entry = ""
                isReplacing = false
                message = check.warning
                keysChanged(removed: false)
            } catch {
                message = "Leafy couldn't save the key in the Keychain. Try again."
            }
        }
    }

    private func remove() {
        guard let account else { return }
        KeychainStore.remove(account)
        storedKey = nil
        message = nil
        keysChanged(removed: true)
    }

    private func keysChanged(removed: Bool) {
        if let providerId = provider.providerId { SyncService.shared.aiKeyChanged(providerId: providerId, removed: removed) }
        onChange()
    }
}

/// Key checks and display (pure, testable).
enum SettingsKeyRules {
    struct Checked: Equatable {
        var key: String
        /// A gentle note when the key doesn't look like this provider's (it is still saved).
        var warning: String?
    }

    enum Problem: Error, Equatable {
        case empty
        case hasSpaces
        case tooShort

        var message: String {
            switch self {
            case .empty: return "Paste your key first."
            case .hasSpaces: return "Keys don't contain spaces. Check that you copied the whole key and nothing else."
            case .tooShort: return "That key looks too short. Check that you copied all of it."
            }
        }
    }

    static let minimumLength = 20

    static func validate(_ raw: String, provider: AIProviderChoice) -> Result<Checked, Problem> {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return .failure(.empty) }
        guard !key.contains(where: { $0.isWhitespace }) else { return .failure(.hasSpaces) }
        guard key.count >= minimumLength else { return .failure(.tooShort) }
        guard let prefix = expectedPrefix(provider), !key.hasPrefix(prefix) else { return .success(Checked(key: key)) }
        return .success(Checked(key: key, warning: "Saved. \(provider.title) keys usually start with “\(prefix)”, so check it's the right one if answers don't work."))
    }

    static func expectedPrefix(_ provider: AIProviderChoice) -> String? {
        switch provider {
        case .claude: return "sk-ant-"
        case .groq: return "gsk_"
        case .onDevice: return nil
        }
    }

    /// "•••• 9xQ2"
    static func masked(_ key: String) -> String {
        "•••• \(key.suffix(4))"
    }

    static func placeholder(for provider: AIProviderChoice) -> String {
        switch provider {
        case .claude: return "Paste your Claude key (sk-ant-…)"
        case .groq: return "Paste your Groq key (gsk_…)"
        case .onDevice: return "Key"
        }
    }

    static func whereToGet(_ provider: AIProviderChoice) -> String {
        switch provider {
        case .claude: return "You can create one at console.anthropic.com."
        case .groq: return "You can create one at console.groq.com."
        case .onDevice: return ""
        }
    }

    static func hasKey(_ provider: AIProviderChoice) -> Bool {
        guard let id = provider.providerId else { return true }
        return KeychainStore.string(KeychainStore.Key.provider(id))?.isEmpty == false
    }
}
