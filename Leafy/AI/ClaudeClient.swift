import Foundation
import LeafyAssistantKit

/// Claude over raw HTTPS (Anthropic Messages API, streamed). Uses the kit's wire format: no
/// `thinking`, no `tool_choice`, effort in `output_config`, content blocks echoed back unchanged.
@MainActor
final class ClaudeClient: AssistantModelProvider {
    static let providerName = "Claude"

    private let apiKey: String

    init(apiKey: String) {
        self.apiKey = apiKey
    }

    /// Streams one turn. Text deltas reach `onText` on the main actor, in order.
    func turn(_ request: AssistantTurnRequest, onText: @escaping (String) -> Void) async throws -> AssistantTurn {
        do {
            let urlRequest = try ClaudeWire.urlRequest(apiKey: apiKey, body: ClaudeWire.request(for: request))
            let bytes = try await AIHTTP.open(urlRequest, provider: Self.providerName) { ClaudeWire.errorMessage(from: $0).message }
            var parser = AssistantSSEParser()
            var accumulator = ClaudeStreamAccumulator()
            for try await line in bytes.lines {
                try Task.checkCancellation()
                guard let event = parser.feed(line) else { continue }
                if let text = try accumulator.apply(event) { onText(text) }
                if accumulator.isFinished { break }
            }
            try Task.checkCancellation()
            guard accumulator.isFinished else {
                throw AIServiceError.network("The connection to Claude dropped. Please try again.")
            }
            return accumulator.turn()
        } catch {
            throw AIHTTP.map(error, provider: Self.providerName)
        }
    }
}

/// Groq over its OpenAI-compatible REST API (streamed).
@MainActor
final class GroqClient: AssistantModelProvider {
    static let providerName = "Groq"

    private let apiKey: String

    init(apiKey: String) {
        self.apiKey = apiKey
    }

    func turn(_ request: AssistantTurnRequest, onText: @escaping (String) -> Void) async throws -> AssistantTurn {
        do {
            let urlRequest = try GroqWire.urlRequest(apiKey: apiKey, body: GroqWire.request(for: request))
            let bytes = try await AIHTTP.open(urlRequest, provider: Self.providerName) { GroqWire.errorMessage(from: $0) }
            var parser = AssistantSSEParser()
            var accumulator = GroqStreamAccumulator()
            for try await line in bytes.lines {
                try Task.checkCancellation()
                guard let event = parser.feed(line) else { continue }
                if let text = try accumulator.apply(data: event.data) { onText(text) }
                if accumulator.isFinished { break }
            }
            try Task.checkCancellation()
            guard accumulator.isFinished || accumulator.finishReason != nil else {
                throw AIServiceError.network("The connection to Groq dropped. Please try again.")
            }
            return accumulator.turn()
        } catch {
            throw AIHTTP.map(error, provider: Self.providerName)
        }
    }
}
