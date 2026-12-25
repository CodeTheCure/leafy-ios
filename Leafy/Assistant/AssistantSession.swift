import Foundation
import LeafyAssistantKit
import LeafyCore
import Observation
import UIKit

// CONTRACT (owned by the Assistant work). Onboarding, Today and App Intents use `phase`,
// `transcript`, `reply`, `mood`, `startListening()`, `stopListening()`, `cancel()` and `submit(_:)`.

/// A file to hand to the share sheet (the visit summary PDF).
struct AssistantShareItem: Identifiable {
    let id = UUID()
    var url: URL
}

/// Leafy's assistant pipeline: listen (on-device speech) → urgent-wording check → local router →
/// agent with tools (on-device model first, cloud if chosen) → speak and show the reply. One request
/// at a time; confirmations wait for the person without a clock running.
@MainActor
@Observable
final class AssistantSession {
    static let shared = AssistantSession()

    enum Phase: Equatable {
        case idle, listening, thinking, acting, confirming, speaking, done
        case error(String)
    }

    var phase: Phase = .idle
    /// What Leafy heard (live while listening).
    var transcript = ""
    /// Leafy's reply.
    var reply = ""
    var mood: LeafyMood = .idle

    /// 0…1 microphone level while listening.
    var level: Float = 0
    /// What Leafy is doing right now ("Logging a symptom…").
    private(set) var stepText = ""
    /// A question waiting for "Do it" or "Cancel".
    var confirmation: AssistantConfirmationRequest?
    /// Listening for "yes" or "no" to the question on screen.
    var isHearingAnswer = false
    /// Shown under the question when a spoken answer wasn't clear.
    var answerHint = ""
    /// The microphone is really on, so it is honest to say "Listening".
    var isCapturing = false
    /// Urgent advice for what was said; shown above everything else.
    private(set) var emergency: EmergencyAdvice?
    /// Search hits to show under the reply.
    private(set) var results: [AssistantResultItem] = []
    /// The last request failed in a way worth retrying.
    var canRetry = false
    /// Bumps when the sheet should close (e.g. "never mind", "open my journal").
    private(set) var dismissToken = 0
    /// The visit summary to share.
    var shareItem: AssistantShareItem?

    /// The on-device speech model is downloading (first use on iOS 26).
    var isPreparingSpeech: Bool { speech.isPreparing }

    var isBusy: Bool {
        switch phase {
        case .listening, .thinking, .acting, .confirming, .speaking: return true
        default: return false
        }
    }

    @ObservationIgnored var store: LeafyStore = .shared
    @ObservationIgnored var runId = 0
    @ObservationIgnored var work: Task<Void, Never>?
    @ObservationIgnored var pendingConfirmation: CheckedContinuation<Bool, Never>?
    @ObservationIgnored var listenStartedAt: Date?
    @ObservationIgnored var sttMs: Int?
    @ObservationIgnored var sttProvider: String?
    @ObservationIgnored var conversation: [AssistantMessage] = []
    @ObservationIgnored var conversationTainted = false
    @ObservationIgnored var lastExchangeAt: Date?
    @ObservationIgnored var lastRequest: (text: String, spoken: Bool)?
    @ObservationIgnored var listeningFailed = false
    @ObservationIgnored var lastActivityUpdate = Date.distantPast
    @ObservationIgnored var replyNeedsReset = false
    @ObservationIgnored var meter = SpokenTimeMeter()
    /// How long the person was actually talking; 0 for typed requests.
    @ObservationIgnored var spokenMs = 0
    @ObservationIgnored var conversationSymptomId: String?

    var speech: SpeechInputEngine { .shared }
    var voice: SpeechVoiceOutput { .shared }

    /// Speak replies unless the person turned it off or VoiceOver is already reading the screen.
    var shouldSpeak: Bool { AppSettings.shared.speakReplies && !UIAccessibility.isVoiceOverRunning }

    // MARK: - Typed requests, retry, cancel

    /// Handles a typed (or already transcribed) request and returns when Leafy is done.
    func submit(_ text: String) async {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        // A typed yes or no answers the question on screen.
        if confirmation != nil, let answer = AssistantYesNo.parse(clean) {
            resolveConfirmation(answer)
            await work?.value
            return
        }
        if speech.isRunning { speech.cancel() }
        stopCurrentWork()
        clearForNewRequest()
        sttMs = nil
        spokenMs = 0
        let task = Task { [weak self] in
            guard let self else { return }
            await self.handle(clean, spoken: false)
        }
        work = task
        await task.value
    }

    /// Tries the last thing again: listening, or the last request.
    func retry() async {
        if listeningFailed || lastRequest == nil {
            await startListening()
        } else if let last = lastRequest {
            stopCurrentWork()
            clearForNewRequest()
            let task = Task { [weak self] in
                guard let self else { return }
                await self.handle(last.text, spoken: last.spoken)
            }
            work = task
            await task.value
        }
    }

    /// Cancels whatever Leafy is doing.
    func cancel() {
        speech.cancel()
        stopCurrentWork()
        level = 0
        stepText = ""
        phase = .idle
        mood = .idle
        LiveActivityController.shared.endAssistant(finalText: nil)
    }

    /// Called when the sheet opens: a finished request is cleared so Leafy starts fresh.
    func prepareForPresentation() {
        guard !isBusy else { return }
        clearForNewRequest()
        transcript = ""
        phase = .idle
        mood = .idle
    }

    /// Called when the sheet closes: stop listening, speaking or waiting (finished work is kept).
    func sheetDidDisappear() {
        if isBusy { cancel() }
    }

    func stopCurrentWork() {
        runId += 1
        resolveConfirmation(false)
        work?.cancel()
        work = nil
        voice.stop()
    }

    func clearForNewRequest() {
        reply = ""
        results = []
        emergency = nil
        stepText = ""
        confirmation = nil
        canRetry = false
        shareItem = nil
    }

    // MARK: - Feedback

    func showProgress(_ text: String, mood newMood: LeafyMood, runId id: Int) {
        guard id == runId else { return }
        phase = .acting
        stepText = text
        replyNeedsReset = true
        if emergency == nil { mood = newMood }
        LiveActivityController.shared.updateAssistant(phase: .working, headline: text, detail: transcript)
    }

    func announce(_ text: String) {
        guard UIAccessibility.isVoiceOverRunning, !text.isEmpty else { return }
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    func haptic(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard AppSettings.shared.haptics else { return }
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }

    func requestDismiss() {
        dismissToken += 1
    }

    func setResults(_ items: [AssistantResultItem]) {
        results = items
    }

    func setEmergency(_ advice: EmergencyAdvice?) {
        emergency = advice
    }

    func setStep(_ text: String) {
        stepText = text
    }

    func markRetryable(_ value: Bool) {
        canRetry = value
    }
}
