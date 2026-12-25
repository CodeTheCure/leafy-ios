import Foundation
import LeafyAssistantKit
import LeafyCore

// Listening for a request, and for "yes" or "no" while a question is on screen.
extension AssistantSession {
    /// Starts on-device listening with a live transcript. With a question on screen, listens for the
    /// answer instead of dropping the question.
    func startListening() async {
        if confirmation != nil {
            await answerByVoice()
            return
        }
        if phase == .listening && speech.isRunning { return }
        stopCurrentWork()
        // Dictation in a text field gives way to the assistant, keeping what it heard.
        DictationService.shared.finishNow()
        if speech.isRunning { speech.cancel() }
        clearForNewRequest()
        listeningFailed = false
        isCapturing = false
        meter = SpokenTimeMeter()
        phase = .listening
        mood = .listening
        LiveActivityController.shared.updateAssistant(phase: .listening, headline: "Listening…", detail: "")
        AssistantContactLookup.preloadNames()
        listenStartedAt = Date()
        let id = runId
        let hints = AssistantVocabulary.hints(entries: store.dictionary, extra: store.activeMedications.map(\.name))
        do {
            try await speech.start(
                hints: hints,
                silence: AppSettings.shared.endOfSpeechSilence,
                onPartial: { [weak self] text in self?.heardPartial(text) },
                onLevel: { [weak self] value in self?.level = value },
                onCapturing: { [weak self] in
                    self?.isCapturing = true
                    self?.announce("Listening")
                },
                onInterrupted: { [weak self] text in self?.heardInterruption(text) },
                onFinal: { [weak self] text in self?.heardFinal(text) })
            sttProvider = speech.backend?.rawValue
        } catch {
            guard id == runId else { return }
            listeningFailed = true
            failListening((error as? LocalizedError)?.errorDescription ?? "Leafy couldn't start listening. You can type instead.")
        }
    }

    /// Stops listening and handles what was heard.
    func stopListening() {
        guard phase == .listening || isHearingAnswer else { return }
        speech.stop()
    }

    private func failListening(_ message: String) {
        level = 0
        canRetry = true
        phase = .error(message)
        mood = .error
        announce(message)
        LiveActivityController.shared.endAssistant(finalText: nil)
    }

    private func heardPartial(_ text: String) {
        guard phase == .listening else { return }
        transcript = text
        let now = Date()
        meter.heard(at: now)
        if now.timeIntervalSince(lastActivityUpdate) >= 1.5 {
            lastActivityUpdate = now
            LiveActivityController.shared.updateAssistant(phase: .listening, headline: "Listening…", detail: text)
        }
    }

    /// A call or alarm took the microphone: half a sentence is shown but not acted on. Urgent words in it
    /// still get their advice, on screen only.
    func heardInterruption(_ text: String) {
        level = 0
        transcript = text
        listeningFailed = true
        canRetry = true
        reply = "I stopped because something else needed the microphone. Tap the microphone to try again."
        phase = .done
        mood = .idle
        if let advice = EmergencyAdvice.check(text, regionCode: Locale.current.region?.identifier) {
            setEmergency(advice)
            mood = .caring
            haptic(.warning)
            announce("\(advice.title). \(advice.message)")
        }
        announce(reply)
        LiveActivityController.shared.endAssistant(finalText: nil)
    }

    private func heardFinal(_ text: String) {
        level = 0
        sttMs = listenStartedAt.map { Int(Date().timeIntervalSince($0) * 1000) }
        spokenMs = meter.milliseconds
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            reply = "I didn't catch anything. Tap the microphone to try again, or type below."
            phase = .done
            mood = .idle
            canRetry = true
            listeningFailed = true
            announce(reply)
            LiveActivityController.shared.endAssistant(finalText: nil)
            return
        }
        work = Task { [weak self] in
            guard let self else { return }
            await self.handle(clean, spoken: true)
        }
    }

    // MARK: - Answering a question by voice

    static let answerHintText = "Say yes or no, or tap a button."

    func answerByVoice() async {
        guard confirmation != nil, !isHearingAnswer else { return }
        voice.stop()
        if speech.isRunning { speech.cancel() }
        answerHint = ""
        isHearingAnswer = true
        do {
            try await speech.start(
                hints: ["yes", "no", "do it", "cancel"],
                silence: AppSettings.shared.endOfSpeechSilence,
                onPartial: { _ in },
                onLevel: { [weak self] value in self?.level = value },
                onCapturing: { [weak self] in self?.announce("Listening for yes or no") },
                onCancel: { [weak self] in self?.isHearingAnswer = false },
                onFinal: { [weak self] text in self?.heardAnswer(text) })
        } catch {
            isHearingAnswer = false
            answerHint = "I couldn't use the microphone. Tap a button instead."
            announce(answerHint)
        }
    }

    func heardAnswer(_ text: String) {
        isHearingAnswer = false
        level = 0
        guard confirmation != nil else { return }
        // "No, I can't breathe" is not an answer to wait on.
        if EmergencyAdvice.check(text, regionCode: Locale.current.region?.identifier) != nil {
            handleUrgentAnswer(text)
        } else if let yes = AssistantYesNo.parse(text) {
            resolveConfirmation(yes)
        } else {
            answerHint = Self.answerHintText
            announce(answerHint)
            if shouldSpeak { voice.say(answerHint) }
        }
    }

    /// Drops the question (nothing it asked about is done) and shows the urgent advice.
    private func handleUrgentAnswer(_ text: String) {
        stopCurrentWork()
        clearForNewRequest()
        sttMs = nil
        spokenMs = 0
        work = Task { [weak self] in await self?.handle(text, spoken: true) }
    }

    // MARK: - Confirmation

    func confirmPending() { resolveConfirmation(true) }

    func declinePending() { resolveConfirmation(false) }

    /// Shows the question and waits for the person (no timeout; the work clock is paused by the executor).
    func requestConfirmation(_ request: AssistantConfirmationRequest, runId id: Int) async -> Bool {
        guard id == runId, !Task.isCancelled else { return false }
        resolveConfirmation(false)
        confirmation = request
        phase = .confirming
        mood = .confirm
        LiveActivityController.shared.updateAssistant(phase: .working, headline: "Waiting for you", detail: request.title)
        announce("\(request.title) \(request.summary)")
        if shouldSpeak { voice.say(request.title) }
        let answer = await withCheckedContinuation { continuation in pendingConfirmation = continuation }
        confirmation = nil
        if id == runId {
            phase = .acting
            mood = emergency == nil ? .working : .caring
        }
        return answer
    }

    func resolveConfirmation(_ value: Bool) {
        if isHearingAnswer {
            isHearingAnswer = false
            speech.cancel()
        }
        answerHint = ""
        let continuation = pendingConfirmation
        pendingConfirmation = nil
        confirmation = nil
        continuation?.resume(returning: value)
    }
}
