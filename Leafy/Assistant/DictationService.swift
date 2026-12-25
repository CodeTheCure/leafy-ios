import Foundation
import LeafyAssistantKit
import LeafyCore
import Observation

// CONTRACT (owned by the Assistant work): plain on-device dictation for text fields (chat
// composer, notes). It reuses the assistant's speech engine, so only one of them listens at a time.

@MainActor
@Observable
final class DictationService {
    static let shared = DictationService()

    private(set) var isListening = false
    /// Live transcript while listening.
    private(set) var transcript = ""
    /// 0…1 input level for a simple meter.
    private(set) var level: Float = 0

    private var engine: SpeechInputEngine { .shared }

    /// Starts listening. `onFinal` gets the full text after end-of-speech silence or `stop()`.
    /// Throws `SpeechInputError` with plain words when listening can't start (typing still works).
    func start(onFinal: @escaping @MainActor (String) -> Void) async throws {
        guard !isListening else { return }
        if engine.isRunning { throw SpeechInputError.busy }
        transcript = ""
        level = 0
        isListening = true
        let store = LeafyStore.shared
        let hints = AssistantVocabulary.hints(entries: store.dictionary, extra: store.activeMedications.map(\.name))
        do {
            try await engine.start(
                hints: hints,
                silence: AppSettings.shared.endOfSpeechSilence,
                onPartial: { [weak self] text in self?.transcript = text },
                onLevel: { [weak self] value in self?.level = value },
                onCancel: { [weak self] in
                    self?.isListening = false
                    self?.level = 0
                },
                onFinal: { [weak self] text in
                    let corrected = AssistantVocabulary.apply(text, entries: LeafyStore.shared.dictionary)
                    self?.isListening = false
                    self?.level = 0
                    self?.transcript = corrected
                    onFinal(corrected)
                })
        } catch {
            isListening = false
            level = 0
            throw error
        }
    }

    /// Hands over what was heard right away, so the assistant can take the microphone.
    func finishNow() {
        guard isListening else { return }
        engine.finishNow()
    }

    /// Stops listening and delivers what was heard.
    func stop() {
        guard isListening else { return }
        engine.stop()
    }
}
