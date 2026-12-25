import AVFoundation
import Foundation

/// Leafy's voice: `AVSpeechSynthesizer` with the person's rate and voice. `speak` returns when the
/// words have been said (or `stop()` cut them off).
@MainActor
final class SpeechVoiceOutput: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = SpeechVoiceOutput()

    /// AVSpeechUtterance rates Leafy allows (0.5 is the system default).
    static let rateRange: ClosedRange<Double> = 0.3...0.6

    private let synthesizer = AVSpeechSynthesizer()
    private var waiting: [ObjectIdentifier: CheckedContinuation<Void, Never>] = [:]

    var isSpeaking: Bool { synthesizer.isSpeaking }

    override init() {
        super.init()
        synthesizer.delegate = self
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                               object: nil, queue: .main) { notification in
            let began = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began
            guard began else { return }
            Task { @MainActor in SpeechVoiceOutput.shared.stop() }
        }
    }

    /// Says `text` (after anything already queued) and waits until it's done.
    func speak(_ text: String) async {
        guard let utterance = prepare(text) else { return }
        await withCheckedContinuation { continuation in
            waiting[ObjectIdentifier(utterance)] = continuation
            synthesizer.speak(utterance)
        }
    }

    /// Queues `text` right now without waiting, so it is heard before anything said later
    /// (urgent advice and confirmation questions).
    func say(_ text: String) {
        guard let utterance = prepare(text) else { return }
        synthesizer.speak(utterance)
    }

    private func prepare(_ text: String) -> AVSpeechUtterance? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        SpeechAudioSession.activateForSpeaking()
        return Self.utterance(for: clean)
    }

    func stop() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        let pending = waiting
        waiting = [:]
        pending.values.forEach { $0.resume() }
    }

    static func utterance(for text: String) -> AVSpeechUtterance {
        let settings = AppSettings.shared
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = Float(min(max(settings.speechRate, rateRange.lowerBound), rateRange.upperBound))
        utterance.voice = voice(identifier: settings.voiceIdentifier)
        utterance.prefersAssistiveTechnologySettings = true
        utterance.postUtteranceDelay = 0.1
        return utterance
    }

    static func voice(identifier: String) -> AVSpeechSynthesisVoice? {
        if !identifier.isEmpty, let chosen = AVSpeechSynthesisVoice(identifier: identifier) { return chosen }
        return AVSpeechSynthesisVoice(language: Locale.current.identifier.replacingOccurrences(of: "_", with: "-"))
            ?? AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
    }

    private func finished(_ id: ObjectIdentifier) {
        waiting.removeValue(forKey: id)?.resume()
        // Let other audio resume, unless listening started in the meantime (the mic owns the session).
        if !synthesizer.isSpeaking && waiting.isEmpty && !SpeechInputEngine.shared.isRunning {
            SpeechAudioSession.deactivate()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.finished(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.finished(id) }
    }
}
