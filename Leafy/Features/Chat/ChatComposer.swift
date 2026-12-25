import SwiftUI

/// Multiline text field + dictation + send (or stop while Leafy answers).
struct ChatComposer: View {
    @Binding var text: String
    var isResponding: Bool
    var onSend: () -> Void
    var onStop: () -> Void

    @FocusState private var isFocused: Bool

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isResponding }

    var body: some View {
        VStack(spacing: LeafySpacing.s) {
            ChatDictationTranscript()
            HStack(alignment: .bottom, spacing: LeafySpacing.s) {
                ChatDictationControl { words in text = ChatTextJoin.append(words, to: text) }
                TextField("Ask Leafy about your notes", text: $text, axis: .vertical)
                    .font(.lfBody)
                    .lineLimit(1...6)
                    .focused($isFocused)
                    .padding(.horizontal, LeafySpacing.m)
                    .padding(.vertical, 11)
                    .frame(minHeight: LeafySpacing.target)
                    .background(Color.lfSurface2, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .accessibilityLabel("Message to Leafy")
                if isResponding {
                    Button(action: onStop) {
                        Image(systemName: "stop.fill")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.lfBg)
                            .frame(width: LeafySpacing.target, height: LeafySpacing.target)
                            .background(Color.lfInk, in: Circle())
                            .leafyIconInCircle()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Stop Leafy's answer")
                } else {
                    Button(action: send) {
                        Image(systemName: "arrow.up")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(canSend ? Color.lfAccentInk : Color.lfInkFaint)
                            .frame(width: LeafySpacing.target, height: LeafySpacing.target)
                            .background(canSend ? Color.lfAccent : Color.lfGhost, in: Circle())
                            .leafyIconInCircle()
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .accessibilityLabel("Send")
                }
            }
        }
        .padding(.horizontal, LeafySpacing.l)
        .padding(.vertical, LeafySpacing.s)
        .background(Color.lfBgRaised)
    }

    private func send() {
        guard canSend else { return }
        onSend()
    }
}
