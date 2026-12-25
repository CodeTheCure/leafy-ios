import Foundation
import FoundationModels
import LeafyAssistantKit
import LeafyCore

/// Apple's on-device model (Foundation Models, iOS 26 with Apple Intelligence). Nothing leaves the
/// phone. Older systems and ineligible devices get a plain explanation instead.
enum OnDeviceModel {
    static let providerLabel = "apple-foundation-models"

    static let gettingReady = "Apple Intelligence is still getting ready on this iPhone. "
        + "Timers, reminders, doses, symptoms and notes work in the meantime."

    /// The model files aren't there yet. iOS reports this as a Model Catalog error (5000, "There are
    /// no underlying assets"), sometimes wrapped in a generation error with code -1.
    static func isMissingAssets(_ error: Error) -> Bool {
        let top = error as NSError
        if top.domain.contains("GenerationError") && top.code == -1 { return true }
        var pending = [top]
        var seen = 0
        while let next = pending.popLast(), seen < 8 {
            seen += 1
            if next.domain.contains("ModelCatalog") && next.code == 5000 { return true }
            let text = "\(next.localizedDescription) \(next.userInfo)"
            if text.contains("no underlying assets") || (text.contains("ModelCatalog") && text.contains("5000")) { return true }
            pending += [next.userInfo[NSUnderlyingErrorKey] as? NSError].compactMap { $0 }
            pending += (next.userInfo[NSMultipleUnderlyingErrorsKey] as? [NSError]) ?? []
        }
        return false
    }

    static var status: AIStatus {
        guard #available(iOS 26.0, *) else {
            return .unavailable("On-device AI needs iOS 26 with Apple Intelligence. You can add a Claude or Groq key in Settings → AI.")
        }
        return OnDeviceFoundation.status
    }
}

@available(iOS 26.0, *)
enum OnDeviceFoundation {
    /// Tool calls allowed per request (each call counts as a round on device).
    static let maxToolCalls = LeafyAssistantKit.maxToolRounds

    static var status: AIStatus {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .ready("Apple Intelligence on this iPhone is ready. Nothing leaves your phone.")
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return .unavailable("This iPhone can't run Apple Intelligence. You can add a Claude or Groq key in Settings → AI.")
            case .appleIntelligenceNotEnabled:
                return .unavailable("Apple Intelligence is turned off. Turn it on in the Settings app, or add a Claude or Groq key in Settings → AI.")
            case .modelNotReady:
                return .unavailable(OnDeviceModel.gettingReady)
            @unknown default:
                return .unavailable("Apple Intelligence isn't available right now. You can add a Claude or Groq key in Settings → AI.")
            }
        }
    }

    // MARK: - Chat

    /// Plain streamed chat. Earlier turns go into the instructions (the model's window is small).
    @MainActor
    static func streamChat(system: String, messages: [AIChatMessage], onDelta: @escaping @MainActor (String) -> Void) async throws -> String {
        guard let last = messages.last(where: { $0.role == .user }) else { return "" }
        let earlier = messages.dropLast().suffix(6).map { "\($0.role == .user ? "Person" : "Leafy"): \($0.content)" }
        var instructions = system
        if !earlier.isEmpty {
            instructions += "\n\nEarlier in this conversation:\n" + String(earlier.joined(separator: "\n").suffix(2_400))
        }
        let session = LanguageModelSession(model: .default, instructions: instructions)
        return try await stream(session.streamResponse(to: last.content), onDelta: onDelta)
    }

    @MainActor
    static func stream(_ responses: LanguageModelSession.ResponseStream<String>,
                       onDelta: @escaping @MainActor (String) -> Void) async throws -> String {
        var text = ""
        do {
            for try await snapshot in responses {
                try Task.checkCancellation()
                let content = snapshot.content
                if content.hasPrefix(text) {
                    let delta = String(content.dropFirst(text.count))
                    if !delta.isEmpty { onDelta(delta) }
                } else {
                    onDelta(content)
                }
                text = content
            }
        } catch {
            throw map(error)
        }
        return text
    }

    // MARK: - Agent

    /// One assistant request with tools. Foundation Models runs the tool loop itself; each call goes
    /// through `runner` (validation, policy, confirmation) and is capped at `maxToolCalls`.
    @MainActor
    static func runAgent(userText: String, contextText: String, history: [AssistantMessage] = [],
                         initiallyTainted: Bool = false, runner: any AssistantToolRunner,
                         onText: @escaping @MainActor (String) -> Void) async -> AssistantLoopResult {
        let bridge = OnDeviceToolBridge(runner: runner, limit: maxToolCalls, tainted: initiallyTainted)
        let transcript: [AssistantMessage] = [.user(userText), .context(contextText)]
        do {
            let tools = try AssistantToolCatalog.onDevice.map { spec in
                OnDeviceTool(name: spec.name, description: spec.description, parameters: try schema(for: spec)) { input in
                    await bridge.call(spec.name, input: input)
                }
            }
            let session = LanguageModelSession(model: .default, tools: tools, instructions: AssistantPrompts.onDeviceSystem)
            let prompt = AssistantPrompts.onDevicePrompt(history: history, userText: userText, contextText: contextText)
            let text = try await stream(session.streamResponse(to: prompt), onDelta: onText).trimmingCharacters(in: .whitespacesAndNewlines)
            let reply = text.isEmpty ? (bridge.actions.isEmpty ? AssistantReplies.empty : AssistantReplies.done) : text
            return AssistantLoopResult(reply: reply, ok: true, stop: .done, actions: bridge.actions, transcript: transcript,
                                       tainted: bridge.tainted)
        } catch {
            let mapped = map(error)
            let stop: AssistantLoopStop = mapped == .cancelled ? .cancelled : (mapped == .refused ? .refused : .error)
            return AssistantLoopResult(reply: mapped.errorDescription ?? AssistantReplies.failed, ok: false, stop: stop,
                                       actions: bridge.actions, transcript: transcript, tainted: bridge.tainted)
        }
    }

    // MARK: - Schemas

    /// JSON Schema (from the tool catalog) → a Foundation Models generation schema.
    static func schema(for spec: AssistantToolSpec) throws -> GenerationSchema {
        try GenerationSchema(root: dynamic(spec.inputSchema, name: "\(spec.name)_arguments", description: spec.description),
                             dependencies: [])
    }

    static func dynamic(_ schema: JSONValue, name: String, description: String?) -> DynamicGenerationSchema {
        switch schema["type"]?.stringValue {
        case "object":
            let required = Set(schema["required"]?.arrayValue?.compactMap(\.stringValue) ?? [])
            let properties = (schema["properties"]?.objectValue ?? [:]).sorted { $0.key < $1.key }.map { key, value in
                DynamicGenerationSchema.Property(name: key, description: value["description"]?.stringValue,
                                                 schema: dynamic(value, name: "\(name)_\(key)", description: nil),
                                                 isOptional: !required.contains(key))
            }
            return DynamicGenerationSchema(name: name, description: description, properties: properties)
        case "string":
            if let options = schema["enum"]?.arrayValue?.compactMap(\.stringValue), !options.isEmpty {
                return DynamicGenerationSchema(name: name, description: description, anyOf: options)
            }
            return DynamicGenerationSchema(type: String.self)
        case "integer":
            return DynamicGenerationSchema(type: Int.self)
        case "number":
            return DynamicGenerationSchema(type: Double.self)
        case "boolean":
            return DynamicGenerationSchema(type: Bool.self)
        case "array":
            return DynamicGenerationSchema(arrayOf: dynamic(schema["items"] ?? ["type": "string"], name: "\(name)_item", description: nil))
        default:
            return DynamicGenerationSchema(type: String.self)
        }
    }

    // MARK: - Errors

    static func map(_ error: Error) -> AIServiceError {
        if let known = error as? AIServiceError { return known }
        if error is CancellationError { return .cancelled }
        if let toolError = error as? LanguageModelSession.ToolCallError { return map(toolError.underlyingError) }
        if OnDeviceModel.isMissingAssets(error) { return .unavailable(OnDeviceModel.gettingReady) }
        guard let generation = error as? LanguageModelSession.GenerationError else {
            AIHTTP.log.error("On-device model failed: \(error.localizedDescription, privacy: .public)")
            return .server("The on-device model ran into a problem. Please try again.")
        }
        switch generation {
        case .exceededContextWindowSize:
            return .server("That was a bit much for the on-device model. Could you say it more simply?")
        case .assetsUnavailable:
            return .unavailable(OnDeviceModel.gettingReady)
        case .guardrailViolation, .refusal:
            return .refused
        case .unsupportedLanguageOrLocale:
            return .unavailable("The on-device model doesn't support this language yet. You can add a Claude or Groq key in Settings → AI.")
        case .rateLimited, .concurrentRequests:
            return .server("The on-device model is busy. Please try again in a moment.")
        case .decodingFailure, .unsupportedGuide:
            return .server("The on-device model got confused. Could you say it another way?")
        @unknown default:
            return .server("The on-device model ran into a problem. Please try again.")
        }
    }
}

/// A Foundation Models tool built at run time from the catalog's JSON Schema.
@available(iOS 26.0, *)
struct OnDeviceTool: Tool {
    typealias Arguments = GeneratedContent
    typealias Output = String

    let name: String
    let description: String
    let parameters: GenerationSchema
    let handler: @Sendable (JSONValue) async -> String

    init(name: String, description: String, parameters: GenerationSchema, handler: @escaping @Sendable (JSONValue) async -> String) {
        self.name = name
        self.description = description
        self.parameters = parameters
        self.handler = handler
    }

    func call(arguments: GeneratedContent) async throws -> String {
        let input = (try? JSONValue.parse(arguments.jsonString)) ?? .object([:])
        return await handler(input)
    }
}

/// Runs on-device tool calls through the shared executor, counting calls and taint.
@MainActor
final class OnDeviceToolBridge {
    private let runner: any AssistantToolRunner
    private let limit: Int
    private(set) var calls = 0
    private(set) var actions: [AssistantActionRecord] = []
    private(set) var tainted: Bool

    init(runner: any AssistantToolRunner, limit: Int, tainted: Bool = false) {
        self.tainted = tainted
        self.runner = runner
        self.limit = limit
    }

    func call(_ name: String, input: JSONValue) async -> String {
        guard calls < limit else {
            return "Tool limit reached for this request. Don't call more tools; answer the person now."
        }
        calls += 1
        let outcome = await runner.run(AssistantToolCall(id: "ondevice_\(calls)", name: name, input: input), tainted: tainted)
        if let action = outcome.action { actions.append(action) }
        tainted = tainted || outcome.tainted
        return outcome.isError ? "Error: \(outcome.content)" : outcome.content
    }
}
