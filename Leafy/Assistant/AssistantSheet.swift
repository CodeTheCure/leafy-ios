import LeafyAssistantKit
import LeafyCore
import SwiftUI
import UIKit

/// The Leafy assistant sheet (presented by `RootView`; `AppModel.assistantStartsListening` says
/// whether to listen right away). Urgent advice on top, Leafy and an unmistakable voice state, what
/// Leafy heard, the reply, confirmations, suggestions, and typing as an equal to talking.
struct AssistantSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var text = ""
    @FocusState private var isTyping: Bool

    private var session: AssistantSession { .shared }
    private var reduceMotion: Bool { systemReduceMotion || AppSettings.shared.reduceMotion }

    var body: some View {
        @Bindable var session = session
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: LeafySpacing.l) {
                    if let advice = session.emergency {
                        AssistantEmergencyCard(advice: advice)
                            .transition(.opacity)
                    }
                    stage
                    if let request = session.confirmation {
                        AssistantConfirmationCard(request: request, onConfirm: session.confirmPending, onCancel: session.declinePending)
                            .transition(.opacity)
                        if !session.answerHint.isEmpty {
                            Text(session.answerHint)
                                .font(.lfCallout)
                                .foregroundStyle(Color.lfInkMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    AssistantHeardCard(transcript: session.transcript, isListening: session.phase == .listening)
                    if let message = errorMessage {
                        errorCard(message)
                    } else if !session.reply.isEmpty {
                        AssistantReplyCard(reply: session.reply, results: session.results)
                        if session.canRetry {
                            Button { Task { await session.retry() } } label: { Label("Try again", systemImage: "arrow.clockwise") }
                                .buttonStyle(.leafy(.ghost, fullWidth: false))
                        }
                    }
                    // With the keyboard up, the room goes to the conversation.
                    if showsSuggestions && !isTyping {
                        AssistantSuggestionChips(onPick: pick)
                    }
                    if !isTyping {
                        NotADoctorFooter()
                            .frame(maxWidth: .infinity)
                            .padding(.top, LeafySpacing.s)
                    }
                }
                .padding(.horizontal, LeafySpacing.l)
                .padding(.vertical, LeafySpacing.l)
            }
            .scrollDismissesKeyboard(.interactively)
            AssistantComposer(text: $text, isTyping: $isTyping, onSend: send)
        }
        .background(Color.lfBgRaised.ignoresSafeArea())
        .task { await appear() }
        .onDisappear { session.sheetDidDisappear() }
        .onChange(of: session.dismissToken) { _, _ in dismiss() }
        .onChange(of: phaseKey) { _, _ in announcePhase() }
        .onChange(of: AppModel.shared.listenRequest) { _, _ in listenAgain() }
        .sheet(item: $session.shareItem) { item in
            AssistantActivityView(items: [item.url])
                .presentationDetents([.medium, .large])
        }
        .animation(LeafyMotion.standard(reduceMotion: reduceMotion), value: animationKey)
    }

    // MARK: - Sections

    private var header: some View {
        HStack {
            Text("Leafy")
                .font(.lfHeadline)
                .foregroundStyle(Color.lfInk)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.lfInk)
                    .frame(width: LeafySpacing.target, height: LeafySpacing.target)
                    .background(Color.lfGhost, in: Circle())
                    .leafyIconInCircle()
            }
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, LeafySpacing.l)
        .padding(.top, LeafySpacing.m)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var stage: some View {
        VStack(spacing: LeafySpacing.m) {
            if !isTyping {
                LeafySpriteView(mood: session.mood, scale: 5, label: leafyLabel)
                AssistantVoiceIndicator(style: indicatorStyle, level: session.level, reduceMotion: reduceMotion)
            }
            Text(statusText)
                .font(.lfHeadline)
                .foregroundStyle(Color.lfInk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if showsStop {
                Button("Stop") { session.cancel() }
                    .buttonStyle(.leafy(.ghost, fullWidth: false))
                    .accessibilityHint("Stops what Leafy is doing")
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: LeafySpacing.m) {
            Label {
                Text(message)
                    .font(.lfBody)
                    .foregroundStyle(Color.lfInk)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.lfWarn)
            }
            // Side by side when they fit, stacked at large text sizes.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: LeafySpacing.s) { errorButtons }
                VStack(alignment: .leading, spacing: LeafySpacing.s) { errorButtons }
            }
        }
        .padding(LeafySpacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.lfSurface2, in: RoundedRectangle(cornerRadius: LeafyRadius.card, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var errorButtons: some View {
        Button { Task { await session.retry() } } label: { Label("Try again", systemImage: "arrow.clockwise") }
            .buttonStyle(.leafy(.ghost, fullWidth: false))
        Button { isTyping = true } label: { Label("Type instead", systemImage: "keyboard") }
            .buttonStyle(.leafy(.ghost, fullWidth: false))
    }

    // MARK: - State

    private var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var errorMessage: String? {
        if case .error(let message) = session.phase { return message }
        return nil
    }

    private var showsSuggestions: Bool {
        guard session.confirmation == nil else { return false }
        switch session.phase {
        case .idle, .done, .error: return true
        default: return false
        }
    }

    private var showsStop: Bool {
        switch session.phase {
        case .thinking, .acting, .speaking: return true
        default: return false
        }
    }

    private var indicatorStyle: AssistantVoiceIndicator.Style {
        switch session.phase {
        case .idle: return .idle
        case .listening: return .listening
        case .thinking: return .thinking
        case .acting: return .acting
        case .confirming: return .confirming
        case .speaking: return .speaking
        case .done: return session.mood == .success ? .done : .idle
        case .error: return .error
        }
    }

    private var statusText: String {
        switch session.phase {
        case .idle: return "Tap the microphone and talk, or type below."
        case .listening:
            if session.isCapturing { return "Listening… take your time." }
            return session.isPreparingSpeech ? "Getting speech ready on this iPhone…" : "Getting ready…"
        case .thinking: return "Thinking…"
        case .acting: return session.stepText.isEmpty ? "Working on it…" : session.stepText
        case .confirming: return session.isHearingAnswer ? "Say yes or no" : "Waiting for you"
        case .speaking: return "Speaking"
        case .done: return session.mood == .success ? "Done" : "Ready when you are"
        case .error: return "That didn't work"
        }
    }

    private var leafyLabel: String {
        switch session.phase {
        case .listening: return "Leafy, listening"
        case .thinking: return "Leafy, thinking"
        case .acting: return "Leafy, working"
        case .confirming: return "Leafy, waiting for you"
        case .speaking: return "Leafy, speaking"
        case .done: return "Leafy"
        case .error: return "Leafy, something went wrong"
        case .idle: return "Leafy"
        }
    }

    private var phaseKey: String {
        switch session.phase {
        case .error: return "error"
        default: return String(describing: session.phase)
        }
    }

    private var animationKey: String {
        "\(phaseKey)|\(session.confirmation?.id.uuidString ?? "")|\(session.emergency != nil)|\(session.reply.isEmpty)"
    }

    // MARK: - Actions

    private func appear() async {
        AssistantContactLookup.preloadNames()
        session.prepareForPresentation()
        if AppModel.shared.assistantStartsListening {
            await session.startListening()
        } else {
            isTyping = true
        }
    }

    private func send() {
        let message = trimmedText
        guard !message.isEmpty else { return }
        text = ""
        isTyping = false
        Task { await session.submit(message) }
    }

    private func pick(_ suggestion: AssistantSuggestionChips.Suggestion) {
        if suggestion.sendsNow {
            isTyping = false
            Task { await session.submit(suggestion.text) }
        } else {
            text = suggestion.text
            isTyping = true
        }
    }

    /// Talk was asked for again while the sheet is already open.
    private func listenAgain() {
        isTyping = false
        Task { await session.startListening() }
    }

    /// Thinking, working and errors are announced here; listening, questions and replies by the session.
    private func announcePhase() {
        // Nothing may talk over urgent advice.
        guard session.emergency == nil else { return }
        switch session.phase {
        case .thinking: session.announce("Thinking")
        case .acting: session.announce(session.stepText.isEmpty ? "Working on it" : session.stepText)
        case .error(let message): session.announce(message)
        default: break
        }
    }
}

#Preview("Assistant") {
    AssistantSheet()
        .environment(LeafyStore(inMemory: true))
}
