import Foundation
import LeafyAssistantKit
import LeafyCore
import Testing

@Suite("Claude and Groq wire formats")
struct AssistantWireTests {
    // MARK: - Claude request

    @Test func claudeHeadersAndEndpoint() {
        let headers = ClaudeWire.headers(apiKey: "test-key")
        #expect(headers["x-api-key"] == "test-key")
        #expect(headers["anthropic-version"] == "2023-06-01")
        #expect(headers["content-type"] == "application/json")
        #expect(ClaudeWire.endpoint.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(ClaudeWire.defaultModel == "claude-opus-5-5")
        #expect(ClaudeWire.models == ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"])
    }

    @Test(arguments: [AssistantEffort.low, .medium])
    func claudeBodyNeverSendsThinkingOrToolChoice(effort: AssistantEffort) throws {
        let body = ClaudeWire.body(system: "sys", messages: [.user("log a headache")], tools: AssistantToolCatalog.all, effort: effort)
        #expect(body["thinking"] == nil)
        #expect(body["tool_choice"] == nil)
        #expect(body["output_config"]?["effort"] == .string(effort.rawValue))
        #expect(body["stream"] == true)
        #expect(body["model"] == "claude-opus-5-5")
        #expect(body["system"] == "sys")
        #expect(body["max_tokens"]?.intValue == ClaudeWire.defaultMaxTokens)
        let tools = try #require(body["tools"]?.arrayValue)
        #expect(tools.count == AssistantToolCatalog.all.count)
        #expect(tools.allSatisfy { $0["input_schema"]?["type"] == "object" && $0["name"] != nil })
        // The serialized JSON never contains the keys either.
        let text = body.jsonString()
        #expect(!text.contains("\"thinking\""))
        #expect(!text.contains("tool_choice"))
    }

    @Test func claudeBodyOmitsToolsForPlainChat() {
        let body = ClaudeWire.body(model: "claude-haiku-5-5", system: "s", messages: [.user("hi")], tools: [], effort: .medium)
        #expect(body["tools"] == nil)
        #expect(body["model"] == "claude-haiku-5-5")
    }

    @Test func claudeMessagesKeepContentAndGroupToolResults() throws {
        let native: JSONValue = [
            ["type": "thinking", "thinking": "", "signature": "abc"],
            ["type": "tool_use", "id": "toolu_1", "name": "log_symptom", "input": ["symptom": "Headache"]],
            ["type": "tool_use", "id": "toolu_2", "name": "whats_next", "input": [:]],
        ]
        let messages: [AssistantMessage] = [
            .user("log a headache and tell me what's next"),
            .context("Current local date and time: …"),
            .assistant(AssistantReplyTurn(text: "", toolCalls: [], claudeContent: native)),
            .toolResults([
                AssistantToolResult(callId: "toolu_1", name: "log_symptom", content: "{\"ok\":true}"),
                AssistantToolResult(callId: "toolu_2", name: "whats_next", content: "Nothing due", isError: true),
            ]),
        ]
        let json = ClaudeWire.messagesJSON(messages)
        #expect(json.count == 3)
        #expect(json[0]["role"] == "user")
        #expect(json[0]["content"]?.arrayValue?.count == 2)
        #expect(json[1]["role"] == "assistant")
        #expect(json[1]["content"] == native)
        let results = try #require(json[2]["content"]?.arrayValue)
        #expect(json[2]["role"] == "user")
        #expect(results.count == 2)
        #expect(results.allSatisfy { $0["type"] == "tool_result" })
        #expect(results[0]["is_error"] == nil)
        #expect(results[1]["is_error"] == true)
        #expect(results[1]["tool_use_id"] == "toolu_2")
    }

    @Test func claudeURLRequestCarriesHeadersAndBody() throws {
        let body = ClaudeWire.body(system: "s", messages: [.user("hi")], tools: [], effort: .low)
        let request = try ClaudeWire.urlRequest(apiKey: "k", body: body)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "k")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        let decoded = try JSONValue.parse(try #require(request.httpBody))
        #expect(decoded == body)
    }

    // MARK: - Claude stream

    static let claudeStream = #"""
    event: message_start
    data: {"type":"message_start","message":{"id":"msg_1","type":"message","role":"assistant","model":"claude-opus-5-5","content":[],"stop_reason":null,"usage":{"input_tokens":10,"output_tokens":1}}}

    event: content_block_start
    data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig123"}}

    event: content_block_stop
    data: {"type":"content_block_stop","index":0}

    event: content_block_start
    data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}

    event: ping
    data: {"type": "ping"}

    event: content_block_delta
    data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Logging "}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"that now."}}

    event: content_block_stop
    data: {"type":"content_block_stop","index":1}

    event: content_block_start
    data: {"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"toolu_1","name":"log_symptom","input":{}}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":""}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\"symptom\": \"Head"}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"ache\", \"severity\": 6}"}}

    event: content_block_stop
    data: {"type":"content_block_stop","index":2}

    event: message_delta
    data: {"type":"message_delta","delta":{"stop_reason":"tool_use","stop_sequence":null},"usage":{"output_tokens":42}}

    event: message_stop
    data: {"type":"message_stop"}
    """#

    static func feedClaude(_ stream: String) throws -> (ClaudeStreamAccumulator, String) {
        var parser = AssistantSSEParser()
        var accumulator = ClaudeStreamAccumulator()
        var visible = ""
        for line in stream.components(separatedBy: "\n") {
            if let event = parser.feed(line), let text = try accumulator.apply(event) { visible += text }
        }
        return (accumulator, visible)
    }

    @Test func claudeStreamAssemblesTextAndToolInput() throws {
        let (accumulator, visible) = try Self.feedClaude(Self.claudeStream)
        #expect(accumulator.isFinished)
        #expect(accumulator.messageId == "msg_1")
        let turn = accumulator.turn()
        #expect(visible == "Logging that now.")
        #expect(turn.text == "Logging that now.")
        #expect(turn.stop == .toolUse)
        #expect(turn.toolCalls.count == 1)
        #expect(turn.toolCalls[0].id == "toolu_1")
        #expect(turn.toolCalls[0].name == "log_symptom")
        #expect(turn.toolCalls[0].input == ["symptom": "Headache", "severity": 6])
        #expect(turn.invalidCallIds.isEmpty)
        // Content blocks are kept for echoing back, thinking signature included.
        let blocks = try #require(turn.claudeContent?.arrayValue)
        #expect(blocks.count == 3)
        #expect(blocks[0]["type"] == "thinking")
        #expect(blocks[0]["signature"] == "sig123")
        #expect(blocks[2]["input"] == ["symptom": "Headache", "severity": 6])
    }

    @Test func claudeStreamWithoutBlankLinesStillParses() throws {
        let compact = Self.claudeStream.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .joined(separator: "\n")
        let (accumulator, _) = try Self.feedClaude(compact)
        #expect(accumulator.turn().toolCalls.first?.input["severity"] == 6)
    }

    @Test func claudeStreamFlagsInvalidToolJSON() throws {
        let stream = #"""
        event: content_block_start
        data: {"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu_9","name":"create_note","input":{}}}
        event: content_block_delta
        data: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"body\": \"half"}}
        event: message_delta
        data: {"type":"message_delta","delta":{"stop_reason":"max_tokens"}}
        """#
        let (accumulator, _) = try Self.feedClaude(stream)
        let turn = accumulator.turn()
        #expect(turn.stop == .maxTokens)
        #expect(turn.invalidCallIds == ["toolu_9"])
    }

    @Test func claudeStreamErrorEventThrows() {
        var accumulator = ClaudeStreamAccumulator()
        let event = AssistantSSEEvent(event: "error", data: #"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#)
        #expect(throws: ClaudeStreamError.self) { _ = try accumulator.apply(event) }
    }

    @Test(arguments: [
        ("end_turn", AssistantStopReason.endTurn), ("tool_use", .toolUse), ("max_tokens", .maxTokens),
        ("refusal", .refusal), ("pause_turn", .pauseTurn),
    ])
    func claudeStopReasons(raw: String, expected: AssistantStopReason) {
        #expect(AssistantStopReason.claude(raw) == expected)
    }

    // MARK: - Groq

    @Test func groqBodyUsesFunctionsAndBearer() throws {
        #expect(GroqWire.headers(apiKey: "gk")["authorization"] == "Bearer gk")
        #expect(GroqWire.endpoint.absoluteString == "https://api.groq.com/openai/v1/chat/completions")
        let body = GroqWire.body(model: "openai/gpt-oss-120b", system: "sys", messages: [
            .user("hi"), .context("ctx"),
            .assistant(AssistantReplyTurn(text: "", toolCalls: [AssistantToolCall(id: "c1", name: "whats_next", input: ["about": "all"])])),
            .toolResults([AssistantToolResult(callId: "c1", name: "whats_next", content: "nothing"),
                          AssistantToolResult(callId: "c2", name: "x", content: "bad", isError: true)]),
        ], tools: AssistantToolCatalog.all, effort: .low)
        #expect(body["tool_choice"] == nil)
        #expect(body["reasoning_effort"] == "low")
        #expect(body["stream"] == true)
        let tools = try #require(body["tools"]?.arrayValue)
        #expect(tools.allSatisfy { $0["type"] == "function" && $0["function"]?["parameters"]?["type"] == "object" })
        let messages = try #require(body["messages"]?.arrayValue)
        #expect(messages.first?["role"] == "system")
        #expect(messages[3]["tool_calls"]?.arrayValue?.first?["function"]?["arguments"] == #"{"about":"all"}"#)
        #expect(messages[4]["role"] == "tool")
        #expect(messages[5]["tool_call_id"] == "c2")
        let llama = GroqWire.body(model: "llama-3.3-70b-versatile", system: "", messages: [.user("hi")], tools: [], effort: .low)
        #expect(llama["reasoning_effort"] == nil)
    }

    @Test func groqStreamAssemblesToolCallsByIndex() throws {
        let lines = [
            #"data: {"choices":[{"index":0,"delta":{"role":"assistant","content":"On it. "}}]}"#,
            #"data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"id":"call_a","type":"function","function":{"name":"log_symptom","arguments":""}}]}}]}"#,
            #"data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":1,"id":"call_b","type":"function","function":{"name":"set_timer","arguments":"{\"minu"}}]}}]}"#,
            #"data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"function":{"arguments":"{\"symptom\":\"Nausea\","}}]}}]}"#,
            #"data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\"severity\":4}"}}]}}]}"#,
            #"data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":1,"function":{"arguments":"tes\":10}"}}]}}]}"#,
            #"data: {"choices":[{"index":0,"delta":{},"finish_reason":"tool_calls"}]}"#,
            "",
            "data: [DONE]",
        ]
        var parser = AssistantSSEParser()
        var accumulator = GroqStreamAccumulator()
        var visible = ""
        for line in lines {
            if let event = parser.feed(line), let text = try accumulator.apply(data: event.data) { visible += text }
        }
        #expect(accumulator.isFinished)
        let turn = accumulator.turn()
        #expect(visible == "On it. ")
        #expect(turn.stop == .toolUse)
        #expect(turn.toolCalls.map(\.id) == ["call_a", "call_b"])
        #expect(turn.toolCalls[0].input == ["symptom": "Nausea", "severity": 4])
        #expect(turn.toolCalls[1].input == ["minutes": 10])
    }

    @Test func groqStreamErrorsAndFinishReasons() {
        var accumulator = GroqStreamAccumulator()
        #expect(throws: GroqStreamError.self) { _ = try accumulator.apply(data: #"{"error":{"message":"Rate limit"}}"#) }
        #expect(AssistantStopReason.openAI("length") == .maxTokens)
        #expect(AssistantStopReason.openAI("content_filter") == .refusal)
        #expect(AssistantStopReason.openAI("stop") == .endTurn)
    }

    @Test func sseParserHandlesCommentsAndCarriageReturns() {
        var parser = AssistantSSEParser()
        #expect(parser.feed(": keep-alive") == nil)
        #expect(parser.feed("event: ping\r") == nil)
        #expect(parser.feed("data: {}\r") == AssistantSSEEvent(event: "ping", data: "{}"))
        #expect(parser.feed("data: x") == AssistantSSEEvent(event: nil, data: "x"))
    }
}
