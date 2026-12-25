import Foundation

/// What a tool run produced.
public struct AssistantToolOutcome: Hashable, Sendable {
    /// Sent to the model as the tool result.
    public var content: String
    public var isError: Bool
    /// One plain sentence Leafy can say when the router (not a model) ran the tool.
    public var reply: String
    public var action: AssistantActionRecord?
    /// The result holds untrusted text (notes, documents…), so later outward tools must ask first.
    public var tainted: Bool
    /// The person said no to a confirmation.
    public var declined: Bool

    public init(content: String, isError: Bool = false, reply: String, action: AssistantActionRecord? = nil,
                tainted: Bool = false, declined: Bool = false) {
        self.content = content
        self.isError = isError
        self.reply = reply
        self.action = action
        self.tainted = tainted
        self.declined = declined
    }
}

/// What Leafy did, for history and the reply ("Logged a headache").
public struct AssistantActionRecord: Hashable, Sendable {
    public var tool: String
    public var title: String
    public var ok: Bool

    public init(tool: String, title: String, ok: Bool) {
        self.tool = tool
        self.title = title
        self.ok = ok
    }
}

/// Runs tool calls (validation, policy, confirmation and the action itself).
public protocol AssistantToolRunner: AnyObject {
    func run(_ call: AssistantToolCall, tainted: Bool) async -> AssistantToolOutcome
}

/// Working time for one request. Time spent waiting for the person (a confirmation) is paused, so
/// the overall timeout never rushes them.
public final class AssistantWorkClock: @unchecked Sendable {
    private let lock = NSLock()
    private let started: Date
    private var pausedTotal: TimeInterval = 0
    private var pausedAt: Date?
    private let now: () -> Date

    public init(now: @escaping () -> Date = Date.init) {
        self.now = now
        started = now()
    }

    public func pause() {
        lock.lock()
        defer { lock.unlock() }
        if pausedAt == nil { pausedAt = now() }
    }

    public func resume() {
        lock.lock()
        defer { lock.unlock() }
        if let pausedAt {
            pausedTotal += now().timeIntervalSince(pausedAt)
            self.pausedAt = nil
        }
    }

    /// Seconds of working time so far.
    public var elapsed: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        let end = pausedAt ?? now()
        return end.timeIntervalSince(started) - pausedTotal
    }

    public var isPaused: Bool {
        lock.lock()
        defer { lock.unlock() }
        return pausedAt != nil
    }
}

public struct AssistantLoopLimits: Hashable, Sendable {
    public var maxRounds: Int
    public var totalSeconds: TimeInterval
    public var maxTokens: Int

    public init(maxRounds: Int = LeafyAssistantKit.maxToolRounds, totalSeconds: TimeInterval = LeafyAssistantKit.agentTimeout,
                maxTokens: Int = ClaudeWire.defaultMaxTokens) {
        self.maxRounds = maxRounds
        self.totalSeconds = totalSeconds
        self.maxTokens = maxTokens
    }
}

public enum AssistantLoopStop: String, Hashable, Sendable {
    case done, maxRounds, timeout, cancelled, refused, truncated, error
}

public struct AssistantLoopResult: Hashable, Sendable {
    public var reply: String
    public var ok: Bool
    public var stop: AssistantLoopStop
    public var actions: [AssistantActionRecord]
    /// Messages this run added (user, context, assistant and tool turns).
    public var transcript: [AssistantMessage]
    /// The conversation now holds untrusted tool output.
    public var tainted: Bool

    public init(reply: String, ok: Bool, stop: AssistantLoopStop, actions: [AssistantActionRecord] = [],
                transcript: [AssistantMessage] = [], tainted: Bool = false) {
        self.reply = reply
        self.ok = ok
        self.stop = stop
        self.actions = actions
        self.transcript = transcript
        self.tainted = tainted
    }
}

/// Plain replies for the ways a run can end.
public enum AssistantReplies {
    public static let refused = "I can't help with that one."
    public static let truncated = "That got too long for me. Could you ask in a simpler way?"
    public static let timeout = "That took too long, so I stopped."
    public static let cancelled = "Okay, I stopped."
    public static let maxRounds = "I did as much as I could."
    public static let done = "Done."
    public static let empty = "I'm not sure how to help with that. Could you say it another way?"
    public static let failed = "Something went wrong while I was working on that."
    public static let invalidArguments = "The tool arguments were not valid JSON. Try again with a valid object."
}

struct AssistantLoopTimeout: Error {}

/// Provider-neutral agent loop (port of Rivertide `agent/loop.ts`): up to `maxRounds` model rounds
/// within the working-time budget. Each round streams text, then runs the requested tools and returns
/// ALL results in one tool message. Never runs tools from a refused or truncated turn.
public enum AssistantAgentLoop {
    public static func run(provider: any AssistantModelProvider, model: String, system: String,
                           history: [AssistantMessage] = [], userText: String, contextText: String,
                           tools: [AssistantToolSpec], runner: any AssistantToolRunner, effort: AssistantEffort = .medium,
                           limits: AssistantLoopLimits = AssistantLoopLimits(), clock: AssistantWorkClock = AssistantWorkClock(),
                           initiallyTainted: Bool = false, onText: @escaping (String) -> Void) async -> AssistantLoopResult {
        var transcript: [AssistantMessage] = [.user(userText), .context(contextText)]
        var actions: [AssistantActionRecord] = []
        var tainted = initiallyTainted

        func finish(_ stop: AssistantLoopStop, _ reply: String, ok: Bool) -> AssistantLoopResult {
            AssistantLoopResult(reply: reply, ok: ok, stop: stop, actions: actions, transcript: transcript, tainted: tainted)
        }

        for _ in 0..<limits.maxRounds {
            if Task.isCancelled { return finish(.cancelled, AssistantReplies.cancelled, ok: false) }
            let remaining = limits.totalSeconds - clock.elapsed
            if remaining <= 0 { return finish(.timeout, AssistantReplies.timeout, ok: false) }
            let request = AssistantTurnRequest(model: model, system: system, messages: history + transcript, tools: tools,
                                               effort: effort, maxTokens: limits.maxTokens)
            let turn: AssistantTurn
            do {
                turn = try await withTimeout(seconds: remaining) { try await provider.turn(request, onText: onText) }
            } catch is AssistantLoopTimeout {
                return finish(.timeout, AssistantReplies.timeout, ok: false)
            } catch {
                if Task.isCancelled || error is CancellationError { return finish(.cancelled, AssistantReplies.cancelled, ok: false) }
                let message = (error as? LocalizedError)?.errorDescription ?? AssistantReplies.failed
                return finish(.error, message, ok: false)
            }

            // Check why the model stopped BEFORE using its content.
            if turn.stop == .refusal { return finish(.refused, AssistantReplies.refused, ok: false) }
            if turn.toolCalls.isEmpty {
                if turn.stop == .maxTokens && turn.text.trimmed.isEmpty {
                    return finish(.truncated, AssistantReplies.truncated, ok: false)
                }
                transcript.append(.assistant(turn.reply))
                let reply = turn.text.trimmed
                return finish(.done, reply.isEmpty ? (actions.isEmpty ? AssistantReplies.empty : AssistantReplies.done) : reply, ok: true)
            }
            if turn.stop == .maxTokens { return finish(.truncated, AssistantReplies.truncated, ok: false) }

            transcript.append(.assistant(turn.reply))
            var results: [AssistantToolResult] = []
            for call in turn.toolCalls {
                if Task.isCancelled { break } // never start the remaining calls
                if turn.invalidCallIds.contains(call.id) {
                    results.append(AssistantToolResult(callId: call.id, name: call.name, content: AssistantReplies.invalidArguments, isError: true))
                    continue
                }
                let outcome = await runner.run(call, tainted: tainted)
                results.append(AssistantToolResult(callId: call.id, name: call.name, content: outcome.content, isError: outcome.isError))
                if let action = outcome.action { actions.append(action) }
                tainted = tainted || outcome.tainted
            }
            transcript.append(.toolResults(results))
            if Task.isCancelled { return finish(.cancelled, AssistantReplies.cancelled, ok: false) }
            if clock.elapsed >= limits.totalSeconds { return finish(.timeout, AssistantReplies.timeout, ok: actions.contains(where: \.ok)) }
        }
        return finish(.maxRounds, lastText(transcript) ?? AssistantReplies.maxRounds, ok: actions.contains(where: \.ok))
    }

    static func lastText(_ transcript: [AssistantMessage]) -> String? {
        for message in transcript.reversed() {
            if case .assistant(let turn) = message, !turn.text.trimmed.isEmpty { return turn.text.trimmed }
        }
        return nil
    }

    /// Races `operation` against a timer; throws `AssistantLoopTimeout` when time runs out.
    static func withTimeout<T>(seconds: TimeInterval, operation: @escaping () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                throw AssistantLoopTimeout()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw AssistantLoopTimeout() }
            return first
        }
    }
}
