import Foundation
import LeafyCore

/// Claude Messages API wire format (raw HTTPS — there is no official Swift SDK).
/// `POST https://api.anthropic.com/v1/messages`, streamed as server-sent events.
///
/// Rules this follows: no `thinking` parameter (the current models think adaptively by default and
/// reject explicit settings) and no `tool_choice` (auto is the default); effort goes in
/// `output_config`; the assistant's content blocks are echoed back unchanged; all tool results for a
/// turn travel in one user message; `stop_reason` is checked before any tool runs.
public enum ClaudeWire {
    public static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    public static let apiVersion = "2023-06-01"
    public static let defaultModel = "claude-opus-5-5"
    public static let models = ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"]
    public static let defaultMaxTokens = 16_000

    public enum Header {
        public static let apiKey = "x-api-key"
        public static let version = "anthropic-version"
        public static let contentType = "content-type"
    }

    public static func headers(apiKey: String) -> [String: String] {
        [Header.apiKey: apiKey, Header.version: apiVersion, Header.contentType: "application/json", "accept": "text/event-stream"]
    }

    // MARK: - Request

    public static func body(model: String = defaultModel, system: String, messages: [AssistantMessage],
                            tools: [AssistantToolSpec], effort: AssistantEffort, maxTokens: Int = defaultMaxTokens,
                            stream: Bool = true) -> JSONValue {
        var body: [String: JSONValue] = [
            "model": .string(model),
            "max_tokens": .number(Double(maxTokens)),
            "system": .string(system),
            "messages": .array(messagesJSON(messages)),
            "output_config": ["effort": .string(effort.rawValue)],
            "stream": .bool(stream),
            // Automatic prompt caching: the system prompt and tools repeat on every round.
            "cache_control": ["type": "ephemeral"],
        ]
        if !tools.isEmpty { body["tools"] = .array(tools.map(toolJSON)) }
        return .object(body)
    }

    public static func request(for turn: AssistantTurnRequest) -> JSONValue {
        body(model: turn.model, system: turn.system, messages: turn.messages, tools: turn.tools, effort: turn.effort,
             maxTokens: turn.maxTokens)
    }

    public static func toolJSON(_ spec: AssistantToolSpec) -> JSONValue {
        ["name": .string(spec.name), "description": .string(spec.description), "input_schema": spec.inputSchema]
    }

    /// Consecutive user words, context and tool results merge into one user message; assistant turns
    /// are sent back exactly as Claude produced them.
    public static func messagesJSON(_ messages: [AssistantMessage]) -> [JSONValue] {
        var result: [JSONValue] = []
        var pending: [JSONValue] = []
        func flush() {
            guard !pending.isEmpty else { return }
            result.append(["role": "user", "content": .array(pending)])
            pending = []
        }
        for message in messages {
            switch message {
            case .user(let text), .context(let text):
                guard !text.isEmpty else { continue }
                pending.append(["type": "text", "text": .string(text)])
            case .toolResults(let results):
                pending.append(contentsOf: results.map(toolResultJSON))
            case .assistant(let turn):
                flush()
                if let content = turn.claudeContent {
                    result.append(["role": "assistant", "content": content])
                } else if let built = builtContent(turn) {
                    result.append(["role": "assistant", "content": built])
                }
            }
        }
        flush()
        return result
    }

    static func builtContent(_ turn: AssistantReplyTurn) -> JSONValue? {
        var blocks: [JSONValue] = []
        if !turn.text.isEmpty { blocks.append(["type": "text", "text": .string(turn.text)]) }
        for call in turn.toolCalls {
            blocks.append(["type": "tool_use", "id": .string(call.id), "name": .string(call.name), "input": call.input])
        }
        return blocks.isEmpty ? nil : .array(blocks)
    }

    static func toolResultJSON(_ result: AssistantToolResult) -> JSONValue {
        var block: [String: JSONValue] = [
            "type": "tool_result", "tool_use_id": .string(result.callId), "content": .string(result.content),
        ]
        if result.isError { block["is_error"] = true }
        return .object(block)
    }

    public static func urlRequest(apiKey: String, body: JSONValue) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        for (field, value) in headers(apiKey: apiKey) { request.setValue(value, forHTTPHeaderField: field) }
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    /// The `error.message` of an error response body, if there is one.
    public static func errorMessage(from data: Data) -> (type: String?, message: String?) {
        guard let json = try? JSONValue.parse(data) else { return (nil, nil) }
        return (json["error"]?["type"]?.stringValue, json["error"]?["message"]?.stringValue)
    }
}

/// An `error` event inside the stream (e.g. `overloaded_error`).
public struct ClaudeStreamError: Error, Hashable, Sendable {
    public var type: String
    public var message: String
}

/// Builds one `AssistantTurn` from Claude's stream events: message_start, content_block_start
/// (text / tool_use / thinking…), content_block_delta (text_delta, input_json_delta, thinking_delta,
/// signature_delta, citations_delta), content_block_stop, message_delta (stop_reason), message_stop,
/// ping and error.
public struct ClaudeStreamAccumulator: Sendable {
    private var blocks: [Int: [String: JSONValue]] = [:]
    private var partialJSON: [Int: String] = [:]
    private var invalid: Set<String> = []
    public private(set) var stopReason: String?
    public private(set) var messageId: String?
    public private(set) var model: String?
    public private(set) var isFinished = false

    public init() {}

    /// Applies one event; returns visible text to show, if any.
    public mutating func apply(_ event: AssistantSSEEvent) throws -> String? {
        guard let json = try? JSONValue.parse(event.data) else { return nil }
        let type = event.event ?? json["type"]?.stringValue
        switch type {
        case "message_start":
            messageId = json["message"]?["id"]?.stringValue
            model = json["message"]?["model"]?.stringValue
        case "content_block_start":
            guard let index = json["index"]?.intValue, let block = json["content_block"]?.objectValue else { return nil }
            blocks[index] = block
        case "content_block_delta":
            guard let index = json["index"]?.intValue, let delta = json["delta"] else { return nil }
            return applyDelta(delta, at: index)
        case "content_block_stop":
            guard let index = json["index"]?.intValue else { return nil }
            finishBlock(at: index)
        case "message_delta":
            if let reason = json["delta"]?["stop_reason"]?.stringValue { stopReason = reason }
        case "message_stop":
            isFinished = true
        case "error":
            throw ClaudeStreamError(type: json["error"]?["type"]?.stringValue ?? "error",
                                    message: json["error"]?["message"]?.stringValue ?? "The stream failed.")
        default:
            break // ping and anything newer
        }
        return nil
    }

    private mutating func applyDelta(_ delta: JSONValue, at index: Int) -> String? {
        var block = blocks[index] ?? [:]
        defer { blocks[index] = block }
        switch delta["type"]?.stringValue {
        case "text_delta":
            let text = delta["text"]?.stringValue ?? ""
            block["text"] = .string((block["text"]?.stringValue ?? "") + text)
            return text.isEmpty ? nil : text
        case "input_json_delta":
            partialJSON[index, default: ""] += delta["partial_json"]?.stringValue ?? ""
        case "thinking_delta":
            block["thinking"] = .string((block["thinking"]?.stringValue ?? "") + (delta["thinking"]?.stringValue ?? ""))
        case "signature_delta":
            block["signature"] = .string((block["signature"]?.stringValue ?? "") + (delta["signature"]?.stringValue ?? ""))
        case "citations_delta":
            if let citation = delta["citation"] {
                block["citations"] = .array((block["citations"]?.arrayValue ?? []) + [citation])
            }
        default:
            break
        }
        return nil
    }

    private mutating func finishBlock(at index: Int) {
        guard var block = blocks[index], let type = block["type"]?.stringValue,
              type == "tool_use" || type == "server_tool_use" else { return }
        let raw = (partialJSON[index] ?? "").trimmed
        if raw.isEmpty {
            if block["input"] == nil { block["input"] = .object([:]) }
        } else if let parsed = try? JSONValue.parse(raw), case .object = parsed {
            block["input"] = parsed
        } else {
            block["input"] = .object([:])
            if let id = block["id"]?.stringValue { invalid.insert(id) }
        }
        partialJSON[index] = nil
        blocks[index] = block
    }

    /// The turn so far (complete after `message_stop`).
    public func turn() -> AssistantTurn {
        var copy = self
        for index in copy.partialJSON.keys { copy.finishBlock(at: index) }
        let ordered = copy.blocks.keys.sorted().compactMap { copy.blocks[$0] }
        let text = ordered.filter { $0["type"]?.stringValue == "text" }.compactMap { $0["text"]?.stringValue }.joined()
        let calls = ordered.compactMap { block -> AssistantToolCall? in
            guard block["type"]?.stringValue == "tool_use", let id = block["id"]?.stringValue,
                  let name = block["name"]?.stringValue else { return nil }
            return AssistantToolCall(id: id, name: name, input: block["input"] ?? .object([:]))
        }
        return AssistantTurn(text: text, toolCalls: calls, stop: .claude(stopReason),
                             claudeContent: .array(ordered.map { .object($0) }), invalidCallIds: copy.invalid)
    }
}
