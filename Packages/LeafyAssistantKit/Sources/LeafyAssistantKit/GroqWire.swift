import Foundation
import LeafyCore

/// OpenAI-compatible chat completions wire format, used for Groq:
/// `POST https://api.groq.com/openai/v1/chat/completions` with a Bearer key, tools as functions and
/// streamed server-sent events ending in `[DONE]`.
public enum GroqWire {
    public static let endpoint = URL(string: "https://api.groq.com/openai/v1/chat/completions")!
    public static let defaultModel = "openai/gpt-oss-120b"
    public static let defaultMaxTokens = 8_192

    public static func headers(apiKey: String) -> [String: String] {
        ["authorization": "Bearer \(apiKey)", "content-type": "application/json", "accept": "text/event-stream"]
    }

    public static func body(model: String = defaultModel, system: String, messages: [AssistantMessage],
                            tools: [AssistantToolSpec], effort: AssistantEffort, maxTokens: Int = defaultMaxTokens,
                            stream: Bool = true) -> JSONValue {
        var body: [String: JSONValue] = [
            "model": .string(model),
            "messages": .array(messagesJSON(system: system, messages: messages)),
            "max_completion_tokens": .number(Double(maxTokens)),
            "stream": .bool(stream),
        ]
        if !tools.isEmpty { body["tools"] = .array(tools.map(toolJSON)) }
        // Reasoning models on Groq take an effort hint; others reject the field.
        if model.hasPrefix("openai/gpt-oss") { body["reasoning_effort"] = .string(effort.rawValue) }
        return .object(body)
    }

    public static func request(for turn: AssistantTurnRequest) -> JSONValue {
        body(model: turn.model, system: turn.system, messages: turn.messages, tools: turn.tools, effort: turn.effort,
             maxTokens: turn.maxTokens)
    }

    public static func toolJSON(_ spec: AssistantToolSpec) -> JSONValue {
        ["type": "function", "function": [
            "name": .string(spec.name), "description": .string(spec.description), "parameters": spec.inputSchema,
        ]]
    }

    public static func messagesJSON(system: String, messages: [AssistantMessage]) -> [JSONValue] {
        var result: [JSONValue] = system.isEmpty ? [] : [["role": "system", "content": .string(system)]]
        for message in messages {
            switch message {
            case .user(let text), .context(let text):
                guard !text.isEmpty else { continue }
                result.append(["role": "user", "content": .string(text)])
            case .assistant(let turn):
                var entry: [String: JSONValue] = ["role": "assistant", "content": turn.text.isEmpty ? .null : .string(turn.text)]
                if !turn.toolCalls.isEmpty {
                    entry["tool_calls"] = .array(turn.toolCalls.map { call in
                        ["id": .string(call.id), "type": "function",
                         "function": ["name": .string(call.name), "arguments": .string(call.input.jsonString())]]
                    })
                }
                result.append(.object(entry))
            case .toolResults(let results):
                for item in results {
                    result.append(["role": "tool", "tool_call_id": .string(item.callId),
                                   "content": .string(item.isError ? "Error: \(item.content)" : item.content)])
                }
            }
        }
        return result
    }

    public static func urlRequest(apiKey: String, body: JSONValue) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        for (field, value) in headers(apiKey: apiKey) { request.setValue(value, forHTTPHeaderField: field) }
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    public static func errorMessage(from data: Data) -> String? {
        guard let json = try? JSONValue.parse(data) else { return nil }
        return json["error"]?["message"]?.stringValue
    }
}

/// An error object inside an OpenAI-compatible stream.
public struct GroqStreamError: Error, Hashable, Sendable {
    public var message: String
}

/// Assembles a streamed chat completion: `choices[0].delta.content` text, `tool_calls` assembled by
/// index from id / name / argument chunks, and `finish_reason`.
public struct GroqStreamAccumulator: Sendable {
    private struct PartialCall: Sendable {
        var id: String?
        var name = ""
        var arguments = ""
    }

    private var text = ""
    private var calls: [Int: PartialCall] = [:]
    public private(set) var finishReason: String?
    public private(set) var isFinished = false

    public init() {}

    /// Applies one `data:` payload; returns visible text, if any.
    public mutating func apply(data: String) throws -> String? {
        let payload = data.trimmed
        if payload == "[DONE]" {
            isFinished = true
            return nil
        }
        guard let json = try? JSONValue.parse(payload) else { return nil }
        if let error = json["error"] {
            throw GroqStreamError(message: error["message"]?.stringValue ?? "The stream failed.")
        }
        guard let choice = json["choices"]?.arrayValue?.first else { return nil }
        if let reason = choice["finish_reason"]?.stringValue { finishReason = reason }
        let delta = choice["delta"]
        for chunk in delta?["tool_calls"]?.arrayValue ?? [] {
            let index = chunk["index"]?.intValue ?? 0
            var call = calls[index] ?? PartialCall()
            if let id = chunk["id"]?.stringValue, !id.isEmpty { call.id = id }
            if let name = chunk["function"]?["name"]?.stringValue { call.name += name }
            if let arguments = chunk["function"]?["arguments"]?.stringValue { call.arguments += arguments }
            calls[index] = call
        }
        if let content = delta?["content"]?.stringValue, !content.isEmpty {
            text += content
            return content
        }
        return nil
    }

    public func turn() -> AssistantTurn {
        var invalid: Set<String> = []
        let toolCalls = calls.keys.sorted().compactMap { index -> AssistantToolCall? in
            guard let call = calls[index], !call.name.isEmpty else { return nil }
            let id = call.id ?? "call_\(index)"
            let raw = call.arguments.trimmed
            var input: JSONValue = .object([:])
            if !raw.isEmpty {
                if let parsed = try? JSONValue.parse(raw), case .object = parsed {
                    input = parsed
                } else {
                    invalid.insert(id)
                }
            }
            return AssistantToolCall(id: id, name: call.name, input: input)
        }
        return AssistantTurn(text: text, toolCalls: toolCalls, stop: .openAI(finishReason), invalidCallIds: invalid)
    }
}
