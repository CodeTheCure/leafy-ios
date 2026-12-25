import Foundation
import LeafyAssistantKit
import LeafyCore

// Requests the local router can't answer: the on-device model, or a cloud service the person chose.
extension AssistantSession {
    static func unavailableReply(_ text: String, status: String) -> String {
        if text.lowercased().contains("remind") {
            return "What day and time should I remind you? Try “tomorrow at 9” or “on December 30 at 9”, "
                + "or add it on the Reminders screen in Notes."
        }
        return "I can only do simple things right now, like logging symptoms and doses, reminders, timers and notes. \(status)"
    }

    func runAgent(_ text: String, spoken: Bool, runId id: Int) async -> AssistantRunOutcome {
        let ai = AIService.shared
        let status = ai.status
        guard status.isReady else {
            return AssistantRunOutcome(reply: Self.unavailableReply(text, status: status.message),
                                       ok: false, mode: .ask, status: .error, error: status.message, llm: nil)
        }
        if emergency == nil { mood = .thinking }
        let clock = AssistantWorkClock()
        let executor = makeExecutor(origin: .agent, clock: clock, runId: id)
        let contextText = AssistantPrompts.context(now: Date(), userName: store.displayName, spoken: spoken)
        let started = Date()
        let request = AgentRequest(text: text, contextText: contextText, executor: executor, clock: clock, runId: id)

        var provider = ai.activeProvider
        var result = await answer(request, with: provider)
        // iOS can say the on-device model is ready and then find it isn't. Only a consented cloud steps in.
        if provider == .onDevice, result.reply == OnDeviceModel.gettingReady, result.actions.isEmpty,
           let fallback = ai.consentedFallback, id == runId {
            provider = fallback
            reply = ""
            result = await answer(request, with: provider)
        }
        if id == runId { setResults(executor.results) }
        let failed = !result.ok && result.actions.isEmpty && [.error, .timeout, .refused, .truncated].contains(result.stop)
        return AssistantRunOutcome(
            reply: result.reply, ok: result.ok, mode: result.actions.isEmpty ? .ask : .command,
            status: result.stop == .cancelled ? .cancelled : (result.ok ? .ok : .error),
            error: result.ok ? nil : result.reply, actions: result.actions, llm: ai.providerLabel(for: provider),
            llmMs: Int(Date().timeIntervalSince(started) * 1000), failed: failed, tainted: result.tainted,
            symptomId: executor.loggedSymptom?.id)
    }

    private struct AgentRequest {
        var text: String
        var contextText: String
        var executor: AssistantToolExecutor
        var clock: AssistantWorkClock
        var runId: Int
    }

    private func answer(_ request: AgentRequest, with provider: AIProviderChoice) async -> AssistantLoopResult {
        let onText: (String) -> Void = { [weak self] delta in self?.received(delta, runId: request.runId) }
        if provider == .onDevice {
            guard #available(iOS 26.0, *) else {
                return AssistantLoopResult(reply: OnDeviceModel.status.message, ok: false, stop: .error)
            }
            return await runOnDevice(request, onText: onText)
        }
        do {
            let cloud = try AIService.shared.cloudProvider(for: provider)
            return await AssistantAgentLoop.run(
                provider: cloud.provider, model: cloud.model, system: AssistantPrompts.system,
                history: recentConversation(), userText: request.text, contextText: request.contextText,
                tools: AssistantToolCatalog.all, runner: request.executor, effort: .low,
                clock: request.clock, initiallyTainted: conversationTainted, onText: onText)
        } catch {
            return AssistantLoopResult(reply: (error as? LocalizedError)?.errorDescription ?? AssistantReplies.failed,
                                       ok: false, stop: .error)
        }
    }

    private func received(_ delta: String, runId id: Int) {
        guard id == runId else { return }
        if replyNeedsReset {
            reply = ""
            replyNeedsReset = false
        }
        if phase == .acting {
            phase = .thinking
            setStep("")
        }
        reply += delta
    }

    /// Apple's on-device model with a watchdog on working time (confirmations don't count).
    @available(iOS 26.0, *)
    private func runOnDevice(_ request: AgentRequest, onText: @escaping (String) -> Void) async -> AssistantLoopResult {
        let history = recentConversation()
        let tainted = conversationTainted
        let agent = Task { @MainActor in
            await OnDeviceFoundation.runAgent(userText: request.text, contextText: request.contextText, history: history,
                                              initiallyTainted: tainted, runner: request.executor, onText: onText)
        }
        let clock = request.clock
        let watchdog = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                if clock.elapsed >= LeafyAssistantKit.agentTimeout {
                    agent.cancel()
                    return
                }
            }
        }
        let result = await withTaskCancellationHandler {
            await agent.value
        } onCancel: {
            agent.cancel()
        }
        watchdog.cancel()
        if result.stop == .cancelled, clock.elapsed >= LeafyAssistantKit.agentTimeout {
            return AssistantLoopResult(reply: AssistantReplies.timeout, ok: false, stop: .timeout, actions: result.actions,
                                       transcript: result.transcript, tainted: result.tainted)
        }
        return result
    }
}
