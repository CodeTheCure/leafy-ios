import SwiftUI

/// The bottom row of the assistant sheet: typing and the microphone, side by side as equals.
struct AssistantComposer: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Binding var text: String
    var isTyping: FocusState<Bool>.Binding
    var onSend: () -> Void

    private var session: AssistantSession { .shared }
    private var reduceMotion: Bool { systemReduceMotion || AppSettings.shared.reduceMotion }
    private var isListening: Bool { session.phase == .listening || session.isHearingAnswer }

    var body: some View {
        HStack(alignment: .center, spacing: LeafySpacing.s) {
            TextField("Type to Leafy", text: $text)
                .font(.lfBody)
                .foregroundStyle(Color.lfInk)
                .padding(.horizontal, LeafySpacing.m)
                .frame(minHeight: 48)
                .background(Color.lfSurface2, in: RoundedRectangle(cornerRadius: LeafyRadius.control, style: .continuous))
                .focused(isTyping)
                .submitLabel(.send)
                .onSubmit(onSend)
                .accessibilityLabel("Type to Leafy")
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button(action: onSend) {
                    Image(systemName: "arrow.up")
                        .font(.body.weight(.bold))
                        .foregroundStyle(Color.lfAccentInk)
                        .frame(width: 48, height: 48)
                        .background(Color.lfAccent, in: Circle())
                        .leafyIconInCircle()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Send")
            }
            micButton
        }
        .padding(.horizontal, LeafySpacing.l)
        .padding(.vertical, LeafySpacing.m)
        .background(Color.lfBgRaised)
    }

    private var micButton: some View {
        Button(action: toggleMic) {
            ZStack {
                Circle().fill(isListening ? Color.lfInk : Color.lfAccent)
                Image(systemName: isListening ? "stop.fill" : "mic.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(isListening ? Color.lfBg : Color.lfAccentInk)
            }
            .frame(width: 56, height: 56)
            .overlay(
                Circle()
                    .strokeBorder(Color.lfAccent, lineWidth: 3)
                    .scaleEffect(isListening && !reduceMotion ? 1.08 + CGFloat(session.level) * 0.22 : 1.08)
                    .opacity(isListening ? 1 : 0)
            )
            .contentShape(Circle())
            .leafyIconInCircle()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isListening ? "Stop listening" : "Start listening")
        .accessibilityHint(isListening ? "Leafy uses what it heard so far" : "Talk to Leafy. Your words are turned into text on this iPhone.")
    }

    private func toggleMic() {
        if isListening {
            session.stopListening()
        } else {
            isTyping.wrappedValue = false
            Task { await session.startListening() }
        }
    }
}
