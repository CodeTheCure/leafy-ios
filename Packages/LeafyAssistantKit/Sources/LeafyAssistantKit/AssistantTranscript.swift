import Foundation
import LeafyCore

/// How hard the model should think: `low` for quick spoken commands, `medium` for chat.
public enum AssistantEffort: String, Hashable, Sendable {
    case low
    case medium
}

/// The result of one tool call as the model sees it. All results for one turn go back together.
public struct AssistantToolResult: Hashable, Sendable {
    public var callId: String
    public var name: String
    public var content: String
    public var isError: Bool

    public init(callId: String, name: String, content: String, isError: Bool = false) {
        self.callId = callId
        self.name = name
        self.content = content
        self.isError = isError
    }
}

/// What the model said in one turn. `claudeContent` keeps Claude's content blocks (text, tool_use,
/// thinking…) exactly as received so they go back unchanged on the next request.
public struct AssistantReplyTurn: Hashable, Sendable {
    public var text: String
    public var toolCalls: [AssistantToolCall]
    public var claudeContent: JSONValue?

    public init(text: String, toolCalls: [AssistantToolCall] = [], claudeContent: JSONValue? = nil) {
        self.text = text
        self.toolCalls = toolCalls
        self.claudeContent = claudeContent
    }
}

/// Provider-neutral conversation messages.
public enum AssistantMessage: Hashable, Sendable {
    case user(String)
    /// Volatile context (date, time, how the request arrived), sent right after the person's words.
    case context(String)
    case assistant(AssistantReplyTurn)
    /// Every tool result of one turn — one message.
    case toolResults([AssistantToolResult])
}

public enum AssistantStopReason: Hashable, Sendable {
    case endTurn
    case toolUse
    case maxTokens
    case refusal
    case pauseTurn
    case other(String)

    public static func claude(_ raw: String?) -> AssistantStopReason {
        switch raw {
        case "end_turn", "stop_sequence", nil: return .endTurn
        case "tool_use": return .toolUse
        case "max_tokens", "model_context_window_exceeded": return .maxTokens
        case "refusal": return .refusal
        case "pause_turn": return .pauseTurn
        case let other?: return .other(other)
        }
    }

    public static func openAI(_ raw: String?) -> AssistantStopReason {
        switch raw {
        case "stop", nil: return .endTurn
        case "tool_calls", "function_call": return .toolUse
        case "length": return .maxTokens
        case "content_filter": return .refusal
        case let other?: return .other(other)
        }
    }
}

/// One complete model turn.
public struct AssistantTurn: Hashable, Sendable {
    public var text: String
    public var toolCalls: [AssistantToolCall]
    public var stop: AssistantStopReason
    public var claudeContent: JSONValue?
    /// Tool calls whose arguments were not valid JSON — answered with an error, never run.
    public var invalidCallIds: Set<String>

    public init(text: String, toolCalls: [AssistantToolCall] = [], stop: AssistantStopReason = .endTurn,
                claudeContent: JSONValue? = nil, invalidCallIds: Set<String> = []) {
        self.text = text
        self.toolCalls = toolCalls
        self.stop = stop
        self.claudeContent = claudeContent
        self.invalidCallIds = invalidCallIds
    }

    public var reply: AssistantReplyTurn {
        AssistantReplyTurn(text: text, toolCalls: toolCalls, claudeContent: claudeContent)
    }
}

/// One request to a model provider.
public struct AssistantTurnRequest: Sendable {
    public var model: String
    public var system: String
    public var messages: [AssistantMessage]
    public var tools: [AssistantToolSpec]
    public var effort: AssistantEffort
    public var maxTokens: Int

    public init(model: String, system: String, messages: [AssistantMessage], tools: [AssistantToolSpec],
                effort: AssistantEffort, maxTokens: Int) {
        self.model = model
        self.system = system
        self.messages = messages
        self.tools = tools
        self.effort = effort
        self.maxTokens = maxTokens
    }
}

/// A model that answers one turn at a time (Claude, Groq). Text arrives through `onText` as it streams.
public protocol AssistantModelProvider {
    func turn(_ request: AssistantTurnRequest, onText: @escaping (String) -> Void) async throws -> AssistantTurn
}

/// Server-sent events: one `data:` line per event. Each `data:` line is dispatched immediately with
/// the latest `event:` name — both providers send one JSON object per data line, and this also works
/// when the line reader drops the blank separator lines.
public struct AssistantSSEEvent: Hashable, Sendable {
    public var event: String?
    public var data: String

    public init(event: String?, data: String) {
        self.event = event
        self.data = data
    }
}

public struct AssistantSSEParser: Sendable {
    private var eventName: String?

    public init() {}

    public mutating func feed(_ rawLine: String) -> AssistantSSEEvent? {
        var line = rawLine
        if line.hasSuffix("\r") { line.removeLast() }
        if line.isEmpty {
            eventName = nil
            return nil
        }
        if line.hasPrefix(":") { return nil }
        let field: Substring
        var value: Substring
        if let colon = line.firstIndex(of: ":") {
            field = line[..<colon]
            value = line[line.index(after: colon)...]
            if value.hasPrefix(" ") { value = value.dropFirst() }
        } else {
            field = Substring(line)
            value = ""
        }
        switch field {
        case "event":
            eventName = String(value)
            return nil
        case "data":
            let event = AssistantSSEEvent(event: eventName, data: String(value))
            eventName = nil
            return event
        default:
            return nil
        }
    }
}
