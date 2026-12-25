import Foundation
import LeafyAssistantKit
import LeafyCore

// CONTRACT (owned by the Assistant/AI work). Chat, onboarding, settings and the assistant call
// `status` and `streamChat(system:messages:effort:onDelta:)`; keep them stable.

enum AIEffort: String, Sendable {
    /// Quick commands.
    case low
    /// Chat.
    case medium

    var assistantEffort: AssistantEffort {
        switch self {
        case .low: return .low
        case .medium: return .medium
        }
    }
}

struct AIChatMessage: Hashable, Sendable {
    enum Role: String, Sendable { case user, assistant }
    var role: Role
    var content: String
}

enum AIServiceError: LocalizedError, Equatable {
    case notConfigured(String)
    case unavailable(String)
    case refused
    case truncated
    case network(String)
    case server(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .notConfigured(let message), .unavailable(let message), .network(let message), .server(let message):
            return message
        case .refused: return "I can't help with that one."
        case .truncated: return "That got too long for me. Could you ask in a simpler way?"
        case .cancelled: return "Okay, I stopped."
        }
    }
}

enum AIStatus: Equatable {
    case ready(String)
    case needsKey(String)
    case unavailable(String)

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    var message: String {
        switch self {
        case .ready(let text), .needsKey(let text), .unavailable(let text): return text
        }
    }
}

/// The one place Leafy talks to a language model. The provider follows `AppSettings.aiProvider`:
/// Apple's on-device model (default), Claude (raw HTTPS) or Groq (OpenAI-compatible REST). Keys
/// come from the Keychain only.
@MainActor
final class AIService {
    static let shared = AIService()

    /// Max output tokens for a plain chat reply.
    static let chatMaxTokens = 16_000

    private var settings: AppSettings { .shared }

    /// Whether the chosen provider can answer right now, in plain words.
    var status: AIStatus { status(for: activeProvider) }

    /// Who actually answers: the choice, or the consented cloud backup while on-device AI isn't ready.
    var activeProvider: AIProviderChoice {
        CloudConsent.route(chosen: settings.aiProvider, onDeviceReady: OnDeviceModel.status.isReady,
                           consented: CloudConsent.provider(), hasKey: { apiKey(for: $0) != nil })
    }

    /// The backup to try when the on-device model fails although it said it was ready.
    var consentedFallback: AIProviderChoice? {
        guard settings.aiProvider == .onDevice, let choice = CloudConsent.provider(), apiKey(for: choice) != nil else { return nil }
        return choice
    }

    func status(for choice: AIProviderChoice) -> AIStatus {
        switch choice {
        case .onDevice:
            return OnDeviceModel.status
        case .claude:
            return apiKey(for: .claude) == nil
                ? .needsKey("Add your Claude key in Settings → AI.")
                : .ready("Claude is ready. Requests go to Anthropic with your own key.")
        case .groq:
            return apiKey(for: .groq) == nil
                ? .needsKey("Add your Groq key in Settings → AI.")
                : .ready("Groq is ready. Requests go to Groq with your own key.")
        }
    }

    /// The chosen provider runs on this iPhone (Foundation Models) rather than over the network.
    var usesOnDevice: Bool { activeProvider == .onDevice }

    /// For history: "apple-foundation-models", "anthropic:claude-opus-5-5", "groq:openai/gpt-oss-120b".
    var providerLabel: String { providerLabel(for: activeProvider) }

    func providerLabel(for choice: AIProviderChoice) -> String {
        switch choice {
        case .onDevice: return OnDeviceModel.providerLabel
        case .claude: return "anthropic:\(settings.claudeModel.rawValue)"
        case .groq: return "groq:\(settings.groqModel.rawValue)"
        }
    }

    func apiKey(for choice: AIProviderChoice) -> String? {
        guard let providerId = choice.providerId,
              let key = KeychainStore.string(KeychainStore.Key.provider(providerId))?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else { return nil }
        return key
    }

    /// The turn-based cloud provider and model for the current choice, or nil for on-device.
    func cloudProvider() throws -> (provider: any AssistantModelProvider, model: String)? {
        activeProvider == .onDevice ? nil : try cloudProvider(for: activeProvider)
    }

    func cloudProvider(for choice: AIProviderChoice) throws -> (provider: any AssistantModelProvider, model: String) {
        switch choice {
        case .onDevice:
            throw AIServiceError.unavailable(OnDeviceModel.status.message)
        case .claude:
            guard let key = apiKey(for: .claude) else { throw AIServiceError.notConfigured("Add your Claude key in Settings → AI.") }
            return (ClaudeClient(apiKey: key), settings.claudeModel.rawValue)
        case .groq:
            guard let key = apiKey(for: .groq) else { throw AIServiceError.notConfigured("Add your Groq key in Settings → AI.") }
            return (GroqClient(apiKey: key), settings.groqModel.rawValue)
        }
    }

    /// Streams a plain chat reply (no tools). `onDelta` receives text as it arrives; returns the full text.
    func streamChat(system: String, messages: [AIChatMessage], effort: AIEffort = .medium,
                    onDelta: @escaping @MainActor (String) -> Void) async throws -> String {
        let current = status
        guard current.isReady else {
            switch current {
            case .needsKey(let message): throw AIServiceError.notConfigured(message)
            default: throw AIServiceError.unavailable(current.message)
            }
        }
        if usesOnDevice {
            guard #available(iOS 26.0, *) else { throw AIServiceError.unavailable(OnDeviceModel.status.message) }
            var streamed = false
            do {
                return try await OnDeviceFoundation.streamChat(system: system, messages: messages) { delta in
                    streamed = true
                    onDelta(delta)
                }
            } catch AIServiceError.unavailable(let message) {
                guard !streamed, let fallback = consentedFallback else { throw AIServiceError.unavailable(message) }
                return try await cloudChat(fallback, system: system, messages: messages, effort: effort, onDelta: onDelta)
            }
        }
        return try await cloudChat(activeProvider, system: system, messages: messages, effort: effort, onDelta: onDelta)
    }

    private func cloudChat(_ choice: AIProviderChoice, system: String, messages: [AIChatMessage], effort: AIEffort,
                           onDelta: @escaping @MainActor (String) -> Void) async throws -> String {
        let cloud = try cloudProvider(for: choice)
        let request = AssistantTurnRequest(model: cloud.model, system: system, messages: Self.transcript(messages), tools: [],
                                           effort: effort.assistantEffort, maxTokens: Self.chatMaxTokens)
        let turn = try await cloud.provider.turn(request) { delta in onDelta(delta) }
        switch turn.stop {
        case .refusal: throw AIServiceError.refused
        case .maxTokens where turn.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty: throw AIServiceError.truncated
        default: return turn.text
        }
    }

    /// Chat history → provider-neutral messages (consecutive same-role turns merged, user first).
    static func transcript(_ messages: [AIChatMessage]) -> [AssistantMessage] {
        var merged: [AIChatMessage] = []
        for message in messages where !message.content.isEmpty {
            if let last = merged.last, last.role == message.role {
                merged[merged.count - 1].content += "\n\n" + message.content
            } else {
                merged.append(message)
            }
        }
        while let first = merged.first, first.role != .user { merged.removeFirst() }
        return merged.map { message in
            message.role == .user ? .user(message.content) : .assistant(AssistantReplyTurn(text: message.content))
        }
    }
}
