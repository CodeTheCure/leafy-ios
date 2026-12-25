import Foundation
import LeafyAssistantKit
import LeafyCore
import Testing

/// Returns scripted turns and records every request.
final class AssistantScriptedProvider: AssistantModelProvider {
    var turns: [AssistantTurn]
    var requests: [AssistantTurnRequest] = []
    var delayNanoseconds: UInt64 = 0
    var repeatLast = false

    init(_ turns: [AssistantTurn]) {
        self.turns = turns
    }

    func turn(_ request: AssistantTurnRequest, onText: @escaping (String) -> Void) async throws -> AssistantTurn {
        requests.append(request)
        if delayNanoseconds > 0 { try await Task.sleep(nanoseconds: delayNanoseconds) }
        let next: AssistantTurn
        if repeatLast, turns.count == 1 {
            next = turns[0]
        } else {
            next = turns.isEmpty ? AssistantTurn(text: "Done.") : turns.removeFirst()
        }
        if !next.text.isEmpty { onText(next.text) }
        return next
    }
}

final class AssistantRecordingRunner: AssistantToolRunner {
    var calls: [AssistantToolCall] = []
    var taintedFlags: [Bool] = []
    var marksTainted = false

    func run(_ call: AssistantToolCall, tainted: Bool) async -> AssistantToolOutcome {
        calls.append(call)
        taintedFlags.append(tainted)
        return AssistantToolOutcome(content: #"{"ok":true}"#, reply: "Done.",
                                    action: AssistantActionRecord(tool: call.name, title: "Ran \(call.name)", ok: true),
                                    tainted: marksTainted)
    }
}

@Suite("Agent loop")
struct AssistantLoopTests {
    static let twoCalls = [
        AssistantToolCall(id: "a", name: "log_symptom", input: ["symptom": "Headache", "severity": 6]),
        AssistantToolCall(id: "b", name: "whats_next", input: ["about": "all"]),
    ]

    func run(_ provider: AssistantScriptedProvider, runner: AssistantRecordingRunner,
             limits: AssistantLoopLimits = AssistantLoopLimits()) async -> AssistantLoopResult {
        await AssistantAgentLoop.run(provider: provider, model: "claude-opus-5-5", system: "sys", userText: "hi",
                                     contextText: "ctx", tools: AssistantToolCatalog.all, runner: runner, effort: .low,
                                     limits: limits, onText: { _ in })
    }

    @Test func runsToolsThenReturnsAllResultsInOneMessage() async throws {
        let provider = AssistantScriptedProvider([
            AssistantTurn(text: "", toolCalls: Self.twoCalls, stop: .toolUse),
            AssistantTurn(text: "Logged your headache. Nothing else is due today.", stop: .endTurn),
        ])
        let runner = AssistantRecordingRunner()
        let result = await run(provider, runner: runner)
        #expect(result.stop == .done)
        #expect(result.ok)
        #expect(result.reply == "Logged your headache. Nothing else is due today.")
        #expect(runner.calls.map(\.id) == ["a", "b"])
        #expect(result.actions.count == 2)
        #expect(provider.requests.count == 2)
        #expect(provider.requests[1].effort == .low)
        guard case .toolResults(let results) = try #require(provider.requests[1].messages.last) else {
            Issue.record("last message should hold the tool results")
            return
        }
        #expect(results.map(\.callId) == ["a", "b"])
        // The second request carries user, context, assistant and tool results — in that order.
        #expect(provider.requests[1].messages.count == 4)
    }

    @Test func refusedTurnsNeverRunTools() async {
        let provider = AssistantScriptedProvider([AssistantTurn(text: "", toolCalls: Self.twoCalls, stop: .refusal)])
        let runner = AssistantRecordingRunner()
        let result = await run(provider, runner: runner)
        #expect(result.stop == .refused)
        #expect(result.reply == AssistantReplies.refused)
        #expect(runner.calls.isEmpty)
    }

    @Test func truncatedTurnsNeverRunTools() async {
        let provider = AssistantScriptedProvider([AssistantTurn(text: "I'll log", toolCalls: Self.twoCalls, stop: .maxTokens)])
        let runner = AssistantRecordingRunner()
        let result = await run(provider, runner: runner)
        #expect(result.stop == .truncated)
        #expect(runner.calls.isEmpty)
    }

    @Test func invalidArgumentsAreAnsweredNotRun() async throws {
        let provider = AssistantScriptedProvider([
            AssistantTurn(text: "", toolCalls: Self.twoCalls, stop: .toolUse, invalidCallIds: ["a"]),
            AssistantTurn(text: "Okay.", stop: .endTurn),
        ])
        let runner = AssistantRecordingRunner()
        _ = await run(provider, runner: runner)
        #expect(runner.calls.map(\.id) == ["b"])
        guard case .toolResults(let results) = try #require(provider.requests[1].messages.last) else {
            Issue.record("expected tool results")
            return
        }
        #expect(results.first { $0.callId == "a" }?.isError == true)
    }

    @Test func stopsAfterMaxRounds() async {
        let provider = AssistantScriptedProvider([AssistantTurn(text: "", toolCalls: [Self.twoCalls[1]], stop: .toolUse)])
        provider.repeatLast = true
        let runner = AssistantRecordingRunner()
        let result = await run(provider, runner: runner)
        #expect(result.stop == .maxRounds)
        #expect(provider.requests.count == LeafyAssistantKit.maxToolRounds)
        #expect(runner.calls.count == 6)
        #expect(result.ok)
    }

    @Test func timesOutSlowModels() async {
        let provider = AssistantScriptedProvider([AssistantTurn(text: "late", stop: .endTurn)])
        provider.delayNanoseconds = 2_000_000_000
        let runner = AssistantRecordingRunner()
        let result = await run(provider, runner: runner, limits: AssistantLoopLimits(totalSeconds: 0.2))
        #expect(result.stop == .timeout)
        #expect(result.reply == AssistantReplies.timeout)
    }

    @Test func taintCarriesIntoLaterCalls() async {
        let provider = AssistantScriptedProvider([
            AssistantTurn(text: "", toolCalls: [AssistantToolCall(id: "s", name: "search_notes", input: ["query": "x"])], stop: .toolUse),
            AssistantTurn(text: "", toolCalls: [AssistantToolCall(id: "n", name: "create_note", input: ["body": "y"])], stop: .toolUse),
            AssistantTurn(text: "Saved.", stop: .endTurn),
        ])
        let runner = AssistantRecordingRunner()
        runner.marksTainted = true
        let result = await run(provider, runner: runner)
        #expect(runner.taintedFlags == [false, true])
        #expect(result.tainted)
    }

    @Test func emptyReplyFallsBackToPlainWords() async {
        let provider = AssistantScriptedProvider([AssistantTurn(text: "  ", stop: .endTurn)])
        let result = await run(provider, runner: AssistantRecordingRunner())
        #expect(result.reply == AssistantReplies.empty)
    }

    @Test func providerErrorsBecomePlainReplies() async {
        struct Offline: LocalizedError { var errorDescription: String? { "You're offline." } }
        final class Failing: AssistantModelProvider {
            func turn(_ request: AssistantTurnRequest, onText: @escaping (String) -> Void) async throws -> AssistantTurn {
                throw Offline()
            }
        }
        let result = await AssistantAgentLoop.run(provider: Failing(), model: "m", system: "s", userText: "u", contextText: "c",
                                                  tools: [], runner: AssistantRecordingRunner(), onText: { _ in })
        #expect(result.stop == .error)
        #expect(result.reply == "You're offline.")
    }

    @Test func workClockPausesWhileWaitingForThePerson() {
        var current = Date(timeIntervalSince1970: 0)
        let clock = AssistantWorkClock(now: { current })
        current = current.addingTimeInterval(5)
        clock.pause()
        current = current.addingTimeInterval(100)
        #expect(clock.elapsed == 5)
        clock.resume()
        current = current.addingTimeInterval(2)
        #expect(clock.elapsed == 7)
    }
}
