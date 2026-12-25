import Foundation
import LeafyAssistantKit
import LeafyCore
import UIKit

/// How one request ended, for the reply, the sheet and history.
struct AssistantRunOutcome {
    var reply: String
    var ok: Bool
    var mode: HistoryMode
    var status: HistoryStatus
    var error: String?
    var actions: [AssistantActionRecord] = []
    var llm: String?
    var llmMs: Int?
    /// Close the sheet afterwards ("never mind", "open my journal").
    var dismiss = false
    /// Show the error state with "Try again".
    var failed = false
    var declined = false
    var saveToHistory = true
    var tainted = false
    /// The symptom this request logged or changed, for "make it a 7".
    var symptomId: String?
}

// The request pipeline: urgent check → router → agent → reply.
extension AssistantSession {
    /// Follow-up context ("make it a 7") is kept this long.
    static let conversationMemory: TimeInterval = 10 * 60

    func handle(_ raw: String, spoken: Bool) async {
        runId += 1
        let id = runId
        let started = Date()
        let text = AssistantVocabulary.apply(raw, entries: store.dictionary)
        transcript = text
        lastRequest = (text, spoken)
        reply = ""
        phase = .thinking
        mood = .thinking
        LiveActivityController.shared.updateAssistant(phase: .thinking, headline: "Thinking…", detail: text)

        // 1. Urgent wording first, before anything else and never behind a confirmation.
        if let advice = EmergencyAdvice.check(text, regionCode: Locale.current.region?.identifier) {
            setEmergency(advice)
            mood = .caring
            haptic(.warning)
            announce("\(advice.title). \(advice.message)")
            // Queued now, so whatever is said later comes after the warning, never over it.
            if shouldSpeak { voice.say(advice.spoken) }
        }

        // 2. The local router (instant, offline), else the agent. A requested log still happens.
        let outcome: AssistantRunOutcome
        if let intent = IntentRouter.route(text, context: routerContext()) {
            outcome = await runRouter(intent, spoken: spoken, runId: id)
        } else {
            outcome = await runAgent(text, spoken: spoken, runId: id)
        }
        guard id == runId else { return }
        remember(text, outcome)
        await finish(outcome, heard: text, spoken: spoken, started: started, runId: id)
    }

    func routerContext() -> RouterContext {
        _ = recentConversation()
        let medications = store.activeMedications.map { RouterMedication(id: $0.id, name: $0.name) }
        var context = RouterContext.with(medications: medications, now: Date(), calendar: .current,
                                         isKnownContact: { AssistantContactLookup.isKnownName($0) })
        context.recentSymptom = store.symptomLogs.first { $0.id == conversationSymptomId }?.symptom
        return context
    }

    func makeExecutor(origin: AssistantToolOrigin, clock: AssistantWorkClock, runId id: Int) -> AssistantToolExecutor {
        let executor = AssistantToolExecutor(store: store, origin: origin, clock: clock)
        _ = recentConversation()
        executor.amendableSymptomId = conversationSymptomId
        executor.confirm = { [weak self] request in await self?.requestConfirmation(request, runId: id) ?? false }
        executor.onProgress = { [weak self] text, mood in self?.showProgress(text, mood: mood, runId: id) }
        executor.onShare = { [weak self] url in self?.shareItem = AssistantShareItem(url: url) }
        return executor
    }

    // MARK: - Router

    private func runRouter(_ intent: RouterIntent, spoken: Bool, runId id: Int) async -> AssistantRunOutcome {
        switch intent {
        case .dismiss:
            return AssistantRunOutcome(reply: "Okay.", ok: true, mode: .command, status: .ok, llm: "router", dismiss: true, saveToHistory: false)
        case .answer(let question):
            let saved = question == .time || question == .date || question == .help
            return AssistantRunOutcome(reply: answer(question), ok: true, mode: .ask, status: .ok, llm: "router", saveToHistory: saved)
        case .openScreen(let screen):
            open(screen)
            return AssistantRunOutcome(reply: Self.screenReply(screen), ok: true, mode: .command, status: .ok,
                                       actions: [AssistantActionRecord(tool: "open_screen", title: "Opened \(screen.rawValue)", ok: true)],
                                       llm: "router", dismiss: true)
        case .tool(let call):
            let executor = makeExecutor(origin: .router(spoken: spoken), clock: AssistantWorkClock(), runId: id)
            let result = await executor.run(call, tainted: false)
            if id == runId { setResults(executor.results) }
            return AssistantRunOutcome(reply: result.reply, ok: !result.isError && !result.declined, mode: .command,
                                       status: result.isError ? .error : .ok, error: result.isError ? result.reply : nil,
                                       actions: executor.actions, llm: "router", declined: result.declined, tainted: result.tainted,
                                       symptomId: executor.loggedSymptom?.id)
        }
    }

    func answer(_ question: RouterQuestion) -> String {
        let now = Date()
        switch question {
        case .time:
            return "It's \(AssistantSpoken.time(now))."
        case .date:
            let formatter = DateFormatter()
            formatter.locale = Locale.current
            formatter.setLocalizedDateFormatFromTemplate("EEEEMMMMdyyyy")
            return "It's \(formatter.string(from: now))."
        case .help:
            return AssistantPrompts.help
        case .thanks:
            return "You're welcome."
        case .greeting:
            let name = store.displayName.trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? "Hi. What can I do for you?" : "Hi \(name). What can I do for you?"
        }
    }

    private func open(_ screen: RouterScreen) {
        let model = AppModel.shared
        switch screen {
        case .today: model.selectedTab = .today
        case .journal: model.selectedTab = .journal
        case .symptoms:
            model.journalSection = .symptoms
            model.selectedTab = .journal
        case .medications:
            model.journalSection = .medications
            model.selectedTab = .journal
        case .appointments:
            model.journalSection = .appointments
            model.selectedTab = .journal
        case .chat: model.selectedTab = .chat
        case .notes, .memory:
            model.notesSegment = screen == .memory ? .memory : .notes
            model.selectedTab = .notes
        case .settings: model.selectedTab = .settings
        }
    }

    static func screenReply(_ screen: RouterScreen) -> String {
        switch screen {
        case .today: return "Here's today."
        case .journal: return "Here's your journal."
        case .symptoms: return "Here are your symptoms."
        case .medications: return "Here are your medications."
        case .appointments: return "Here are your appointments."
        case .chat: return "Here's chat."
        case .notes: return "Here are your notes."
        case .memory: return "Here's what I remember."
        case .settings: return "Here are your settings."
        }
    }

    // MARK: - Conversation memory (for follow-ups like "make it a 7")

    func recentConversation() -> [AssistantMessage] {
        guard let last = lastExchangeAt, Date().timeIntervalSince(last) < Self.conversationMemory else {
            forgetConversation()
            return []
        }
        return conversation
    }

    func forgetConversation() {
        conversation = []
        conversationTainted = false
        conversationSymptomId = nil
        lastExchangeAt = nil
    }

    /// The data was removed from this iPhone: nothing that was said or answered may outlive it.
    func forgetEverything() {
        cancel()
        clearForNewRequest()
        forgetConversation()
        transcript = ""
        lastRequest = nil
    }

    private func remember(_ text: String, _ outcome: AssistantRunOutcome) {
        guard outcome.ok || !outcome.actions.isEmpty, !outcome.dismiss else { return }
        _ = recentConversation()
        conversation = Array((conversation + [.user(text), .assistant(AssistantReplyTurn(text: outcome.reply))]).suffix(8))
        conversationTainted = conversationTainted || outcome.tainted
        conversationSymptomId = outcome.symptomId ?? conversationSymptomId
        lastExchangeAt = Date()
    }

    // MARK: - Finishing

    /// After urgent advice, a failure must not take its place: say something calm and short instead.
    static func afterEmergency(_ outcome: AssistantRunOutcome, advice: EmergencyAdvice) -> AssistantRunOutcome {
        guard !outcome.ok, !outcome.declined, outcome.status != .cancelled else { return outcome }
        var result = outcome
        let didSave = outcome.actions.contains(where: \.ok) && advice.kind != .selfHarm
        result.reply = didSave ? "\(advice.nextStep) I did save what I could." : advice.fallbackReply
        result.failed = false
        return result
    }

    private func finish(_ original: AssistantRunOutcome, heard: String, spoken: Bool, started: Date, runId id: Int) async {
        let outcome = emergency.map { Self.afterEmergency(original, advice: $0) } ?? original
        reply = outcome.reply
        setStep("")
        markRetryable(outcome.failed)
        let isEmergency = emergency != nil
        if outcome.ok && !isEmergency { haptic(.success) }
        if !shouldSpeak {
            // One announcement: a second would cut the first off.
            announce(emergency.map { "\($0.title). \($0.message) \(outcome.reply)" } ?? outcome.reply)
        }
        saveHistory(outcome, heard: heard, spoken: spoken, started: started)
        if shouldSpeak && !outcome.reply.isEmpty {
            phase = .speaking
            mood = isEmergency ? .caring : .speaking
            LiveActivityController.shared.updateAssistant(phase: .speaking, headline: "Leafy", detail: outcome.reply)
            await voice.speak(outcome.reply)
            guard id == runId else { return }
        }
        if outcome.failed {
            phase = .error(outcome.reply)
            mood = .error
        } else {
            phase = .done
            mood = isEmergency ? .caring : (outcome.ok ? .success : .idle)
        }
        LiveActivityController.shared.endAssistant(finalText: outcome.reply)
        if outcome.dismiss && !isEmergency { requestDismiss() }
    }

    private func saveHistory(_ outcome: AssistantRunOutcome, heard: String, spoken: Bool, started: Date) {
        guard AppSettings.shared.historyEnabled, outcome.saveToHistory, !heard.isEmpty else { return }
        let workMs = Int(Date().timeIntervalSince(started) * 1000)
        let stt = spoken ? sttMs : nil
        let item = HistoryItem(
            mode: outcome.mode, source: .phone, status: outcome.status, raw: heard, output: outcome.reply,
            durationMs: spoken ? spokenMs : 0, error: outcome.error,
            timings: HistoryItem.Timings(sttMs: stt, llmMs: outcome.llmMs, totalMs: workMs + (stt ?? 0)),
            providers: HistoryItem.Providers(stt: spoken ? sttProvider : nil, llm: outcome.llm),
            actions: outcome.actions.map { HistoryItem.ActionSummary(tool: $0.tool, title: $0.title, ok: $0.ok) })
        store.save(item)
    }
}
