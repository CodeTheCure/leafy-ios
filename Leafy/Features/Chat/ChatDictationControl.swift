import LeafyAssistantKit
import SwiftUI

/// A mic button for text fields (chat composer, note body): on-device dictation with a live
/// transcript. The final words are handed to `onFinal`; errors are explained in plain words.
struct ChatDictationControl: View {
    var onFinal: (String) -> Void
    var size: CGFloat = LeafySpacing.target

    @State private var failure: String?
    private var dictation: DictationService { .shared }
    @State private var isMine = false

    private var isListening: Bool { isMine && dictation.isListening }

    var body: some View {
        Button(action: toggle) {
            Image(systemName: isListening ? "stop.circle.fill" : "mic")
                .font(.title3.weight(.medium))
                .foregroundStyle(isListening ? Color.lfAccent : Color.lfInk)
                .frame(width: size, height: size)
                .background(isListening ? Color.lfAccentSoft : Color.lfGhost, in: Circle())
                .leafyIconInCircle()
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isListening ? "Stop dictation" : "Dictate")
        .accessibilityHint(isListening ? "Stops listening and adds what you said" : "Speak instead of typing. Your words are turned into text on this iPhone.")
        .alert("Dictation isn't available", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
        .onDisappear {
            if isListening { DictationTake.commit() }
            isMine = false
        }
        .onChange(of: dictation.isListening) { _, listening in
            if !listening { isMine = false }
        }
    }

    private func toggle() {
        if isListening {
            dictation.stop()
            return
        }
        isMine = true
        let take = DictationTake { words in onFinal(words) }
        DictationTake.current = take
        Task {
            do {
                try await dictation.start { text in
                    take.finish(text)
                    isMine = false
                }
            } catch {
                isMine = false
                failure = Self.message(for: error)
            }
        }
    }

    static func message(for error: Error) -> String {
        let detail = (error as? LocalizedError)?.errorDescription
        return detail ?? "Leafy couldn't start listening. Check that Leafy can use the microphone and speech recognition in the Settings app, then try again."
    }
}

/// One stretch of dictation, handed to its text field exactly once. The speech engine sends its
/// final words a moment after it is told to stop, which is too late for a field that is being sent,
/// saved or closed, so `commit()` hands over what has been heard so far straight away.
@MainActor
final class DictationTake {
    static var current: DictationTake?

    private var deliver: ((String) -> Void)?

    init(deliver: @escaping (String) -> Void) {
        self.deliver = deliver
    }

    func finish(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { deliver?(clean) }
        deliver = nil
    }

    /// Call before reading a text field that may be receiving dictation.
    static func commit() {
        let service = DictationService.shared
        guard service.isListening else { return }
        current?.finish(AssistantVocabulary.apply(service.transcript, entries: LeafyStore.shared.dictionary))
        current = nil
        service.stop()
    }
}

/// The live words while dictating, shown above a text field.
struct ChatDictationTranscript: View {
    private var dictation: DictationService { .shared }

    var body: some View {
        if dictation.isListening {
            HStack(alignment: .firstTextBaseline, spacing: LeafySpacing.s) {
                Image(systemName: "waveform")
                    .foregroundStyle(Color.lfAccent)
                    .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !reduceMotion)
                    .accessibilityHidden(true)
                Text(dictation.transcript.isEmpty ? "Listening…" : dictation.transcript)
                    .font(.lfCallout)
                    .foregroundStyle(dictation.transcript.isEmpty ? Color.lfInkMuted : Color.lfInk)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, LeafySpacing.m)
            .padding(.vertical, LeafySpacing.s)
            .background(Color.lfAccentSoft, in: RoundedRectangle(cornerRadius: LeafyRadius.control, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(dictation.transcript.isEmpty ? "Listening" : "Heard: \(dictation.transcript)")
        }
    }

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || AppSettings.shared.reduceMotion }
}

/// Joins dictated words onto existing text with sensible spacing.
enum ChatTextJoin {
    static func append(_ addition: String, to text: String, separator: String = " ") -> String {
        let clean = addition.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return text }
        let base = text.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
        guard !base.isEmpty else { return clean }
        return base + separator + clean
    }
}
