import LeafyCore
import SwiftUI

/// One conversation with Leafy: bubbles, a streaming reply, sources and the composer.
struct ChatConversationView: View {
    @State private var conversation: ChatConversation
    @State private var draft = ""
    @State private var openCitation: Citation?
    @State private var isRenaming = false
    @State private var renameText = ""
    @State private var isConfirmingDelete = false

    @Environment(LeafyStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private static let bottomId = "chat-bottom"

    init(sessionId: String, store: LeafyStore, knowledge: ChatKnowledge) {
        _conversation = State(initialValue: ChatConversation(sessionId: sessionId, store: store, knowledge: knowledge))
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: LeafySpacing.l) {
                    if conversation.messages.isEmpty && !conversation.isResponding {
                        ChatStarter { question in send(question) }
                    }
                    ForEach(conversation.messages) { message in
                        ChatBubble(message: message) { openCitation = $0 }
                            .id(message.id)
                    }
                    if let advice = conversation.emergency {
                        AssistantEmergencyCard(advice: advice)
                    }
                    if conversation.isResponding {
                        ChatStreamingBubble(text: conversation.streamingText)
                    }
                    if let error = conversation.errorMessage {
                        ChatErrorCard(message: error, canRetry: conversation.canRetry) { conversation.retry() }
                    }
                    NotADoctorFooter()
                        .padding(.top, LeafySpacing.s)
                        .id(Self.bottomId)
                }
                .padding(.horizontal, LeafySpacing.l)
                .padding(.vertical, LeafySpacing.l)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: conversation.messages.count) { _, _ in scrollToBottom(proxy) }
            .onChange(of: conversation.streamingText) { _, _ in scrollToBottom(proxy, animated: false) }
            .onChange(of: conversation.errorMessage) { _, _ in scrollToBottom(proxy) }
            .onChange(of: conversation.emergency) { _, _ in scrollToBottom(proxy) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ChatComposer(text: $draft, isResponding: conversation.isResponding,
                         onSend: {
                             DictationTake.commit()
                             send(draft)
                         }, onStop: { conversation.stop() })
        }
        .leafyScreenBackground()
        .navigationTitle(conversation.session.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .sheet(item: $openCitation) { citation in
            ChatCitationSheet(citation: citation)
                .leafySheetRoot()
                .presentationDetents([.medium, .large])
                .presentationBackground(Color.lfBgRaised)
        }
        .alert("Rename chat", isPresented: $isRenaming) {
            TextField("Title", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") { conversation.rename(renameText) }
        }
        .confirmationDialog("Delete this chat?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete chat", role: .destructive, action: deleteChat)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The conversation is removed from this iPhone and your synced devices. Your notes and journal stay as they are.")
        }
        .onChange(of: store.revision) { _, _ in conversation.reloadFromStore() }
        .onChange(of: conversation.isGone) { _, isGone in if isGone { dismiss() } }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    renameText = conversation.session.title
                    isRenaming = true
                } label: { Label("Rename", systemImage: "pencil") }
                ShareLink(item: ChatTranscript.text(for: conversation.session)) {
                    Label("Share conversation", systemImage: "square.and.arrow.up")
                }
                Button(role: .destructive) { isConfirmingDelete = true } label: {
                    Label("Delete chat", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(minWidth: LeafySpacing.target, minHeight: LeafySpacing.target)
            }
            .accessibilityLabel("Chat options")
            .disabled(!conversation.isSaved)
        }
    }

    private func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        DictationTake.commit()
        conversation.send(trimmed)
        draft = ""
    }

    private func deleteChat() {
        conversation.stop()
        if store.delete(ChatSession.self, id: conversation.session.id) { conversation.reloadFromStore() }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        if animated {
            withAnimation(LeafyMotion.reduced) { proxy.scrollTo(Self.bottomId, anchor: .bottom) }
        } else {
            proxy.scrollTo(Self.bottomId, anchor: .bottom)
        }
    }
}

/// Leafy's reply while it streams in (or a thinking Leafy before the first words).
struct ChatStreamingBubble: View {
    var text: String

    var body: some View {
        ChatLeafyRow(mood: text.isEmpty ? .thinking : .speaking) {
            Group {
                if text.isEmpty {
                    Text("Leafy is looking through your notes…")
                        .font(.lfBody)
                        .foregroundStyle(Color.lfInkMuted)
                } else {
                    ChatBubbleText(text: text)
                }
            }
            .padding(.horizontal, LeafySpacing.l)
            .padding(.vertical, LeafySpacing.m)
            .background(Color.lfSurface1, in: ChatBubbleShape(isUser: false))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(text.isEmpty ? "Leafy is thinking" : "Leafy is answering: \(text)")
        }
    }
}

/// A failed reply, in plain words, with "Try again".
struct ChatErrorCard: View {
    var message: String
    var canRetry: Bool
    var onRetry: () -> Void

    var body: some View {
        ChatLeafyRow(pose: "think-no-idea-yet") {
            VStack(alignment: .leading, spacing: LeafySpacing.m) {
                Text(message)
                    .font(.lfBody)
                    .foregroundStyle(Color.lfInk)
                    .fixedSize(horizontal: false, vertical: true)
                if canRetry {
                    Button("Try again", action: onRetry)
                        .buttonStyle(.leafy(.ghost, fullWidth: false))
                }
            }
            .padding(LeafySpacing.l)
            .background(Color.lfSurface1, in: RoundedRectangle(cornerRadius: LeafyRadius.card, style: .continuous))
            .accessibilityElement(children: .contain)
        }
    }
}

/// First screen of a new chat: what Leafy can do, plus a few one-tap questions.
struct ChatStarter: View {
    var onAsk: (String) -> Void

    static let suggestions = [
        "What questions do I have for my doctor?",
        "When is my next appointment?",
        "How have my symptoms been this week?",
        "What did I save about side effects?",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.l) {
            LeafySpriteView(mood: .idle, scale: 2.5)
            TwoBeatHeadline(first: "Ask me anything.", second: "I'll look in what you've saved.")
            Text("Leafy answers from your notes, facts, documents and health journal, and shows where each answer came from.")
                .font(.lfCallout)
                .foregroundStyle(Color.lfInkMuted)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: LeafySpacing.s) {
                ForEach(Self.suggestions, id: \.self) { suggestion in
                    Button { onAsk(suggestion) } label: {
                        Text(suggestion).multilineTextAlignment(.leading)
                    }
                    .buttonStyle(ChipButtonStyle())
                    .accessibilityHint("Asks Leafy this question")
                }
            }
        }
        .padding(.bottom, LeafySpacing.l)
    }
}

/// Plain-text copy of a conversation for the share sheet.
enum ChatTranscript {
    static func text(for session: ChatSession) -> String {
        let lines = session.messages.map { message -> String in
            let speaker = message.role == .user ? "You" : "Leafy"
            var line = "\(speaker): \(message.content)"
            if !message.citations.isEmpty {
                line += "\n  Sources: " + message.citations.map(\.title).joined(separator: "; ")
            }
            return line
        }
        return ([session.title, ""] + lines).joined(separator: "\n\n")
    }
}
