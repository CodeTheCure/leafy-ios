import Foundation
import LeafyCore
import LeafyAssistantKit
import Observation
import SwiftUI

/// The engine that answers chat turns. Production uses `AIService.shared`; tests inject their own.
struct ChatResponder {
    var isReady: @MainActor () -> Bool
    var stream: @MainActor (_ system: String, _ messages: [AIChatMessage],
                            _ onDelta: @escaping @MainActor (String) -> Void) async throws -> String

    static let live = ChatResponder(
        isReady: { AIService.shared.status.isReady },
        stream: { system, messages, onDelta in
            try await AIService.shared.streamChat(system: system, messages: messages, effort: .medium, onDelta: onDelta)
        })
}

/// One open conversation: sending, streaming, stopping and retrying. Saves the session to the store
/// when a message completes — never on every streamed delta.
@MainActor
@Observable
final class ChatConversation {
    static let failedMessage = "Leafy couldn't answer just now. Check your internet connection or AI settings, then try again."
    static let emptyReplyMessage = "Leafy didn't find words for that one. Try asking another way."

    private(set) var session: ChatSession
    /// Text arriving from the model for the reply in progress.
    private(set) var streamingText = ""
    private(set) var isResponding = false
    /// Plain-language reason the last reply failed (shown with "Try again").
    private(set) var errorMessage: String?
    /// Set as soon as a message sounds like an emergency. Needs no AI and no connection, and stays
    /// while the conversation is open.
    private(set) var emergency: EmergencyAdvice?
    /// The chat was deleted elsewhere, or with everything else, so the screen showing it closes.
    private(set) var isGone = false

    /// Whether the store has had this chat: then, not finding it there means it was deleted.
    @ObservationIgnored private var hasBeenSaved: Bool
    @ObservationIgnored private let store: LeafyStore
    @ObservationIgnored private let knowledge: ChatKnowledge
    @ObservationIgnored private let responder: ChatResponder
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var pendingCitations: [Citation] = []

    init(sessionId: String, store: LeafyStore, knowledge: ChatKnowledge, responder: ChatResponder = .live) {
        self.store = store
        self.knowledge = knowledge
        self.responder = responder
        let saved = store.item(ChatSession.self, id: sessionId)
        self.hasBeenSaved = saved != nil
        self.session = saved ?? ChatSession(id: sessionId)
    }

    var isSaved: Bool { store.item(ChatSession.self, id: session.id) != nil }
    var messages: [ChatMessage] { session.messages }
    var canRetry: Bool { errorMessage != nil && session.messages.last?.role == .user && !isResponding }

    /// Picks up changes made elsewhere (sync, another screen) while idle.
    func reloadFromStore() {
        guard !closeIfDeleted(), !isResponding, let stored = store.item(ChatSession.self, id: session.id) else { return }
        if stored != session { session = stored }
    }

    /// A deleted chat's words must not stay on screen, or be saved again into the next person's data.
    private func closeIfDeleted() -> Bool {
        guard hasBeenSaved, !isSaved else { return isGone }
        task?.cancel()
        finishResponding()
        session = ChatSession(id: session.id)
        errorMessage = nil
        emergency = nil
        isGone = true
        return true
    }

    // MARK: - Sending

    func send(_ text: String) {
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty, !closeIfDeleted() else { return }
        checkForEmergency(content)
        guard !isResponding else { return }
        errorMessage = nil
        let userMessage = appendUserMessage(content)
        let previous = session.messages.filter { $0.id != userMessage.id }
        start(question: userMessage.content, previous: previous)
    }

    /// Re-asks the last question after a failed reply (the question isn't stored twice).
    func retry() {
        guard canRetry, let last = session.messages.last else { return }
        errorMessage = nil
        checkForEmergency(last.content)
        let previous = Array(session.messages.dropLast())
        start(question: last.content, previous: previous)
    }

    /// Stops the reply in progress; whatever arrived so far is kept.
    func stop() {
        guard isResponding else { return }
        task?.cancel()
        task = nil
        let partial = streamingText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !partial.isEmpty { appendAssistantMessage(partial, citations: pendingCitations) }
        finishResponding()
    }

    func rename(_ title: String) {
        var next = session
        next.title = ChatPrompt.cleanTitle(title)
        next.updatedAt = Date()
        if store.save(next) { session = next }
    }

    // MARK: - Internals

    private func save(_ next: ChatSession) {
        if store.save(next) { hasBeenSaved = true }
    }

    private func checkForEmergency(_ text: String) {
        guard let advice = EmergencyAdvice.check(text, regionCode: Locale.current.region?.identifier) else { return }
        emergency = advice
        announce(advice.spoken)
    }

    @discardableResult
    private func appendUserMessage(_ content: String) -> ChatMessage {
        let now = Date()
        let message = ChatMessage(role: .user, content: content, createdAt: now)
        var next = session
        let isFirstQuestion = !next.messages.contains { $0.role == .user }
        if isFirstQuestion && next.title == ChatSession.defaultTitle {
            next.title = ChatPrompt.title(fromFirstQuestion: content)
        }
        next.messages = next.messages + [message]
        next.updatedAt = now
        session = next
        save(next)
        return message
    }

    private func appendAssistantMessage(_ content: String, citations: [Citation]) {
        let now = Date()
        // Start from the saved copy: another screen may have added to this chat meanwhile.
        let saved = store.item(ChatSession.self, id: session.id)
        var next = saved.flatMap { $0.messages.count >= session.messages.count ? $0 : nil } ?? session
        next.messages = next.messages + [ChatMessage(role: .assistant, content: content, createdAt: now, citations: citations)]
        next.updatedAt = now
        session = next
        // A chat deleted while Leafy was answering stays deleted. One that couldn't be saved is tried again.
        if saved != nil || !hasBeenSaved { save(next) }
    }

    private func start(question: String, previous: [ChatMessage]) {
        isResponding = true
        streamingText = ""
        pendingCitations = []
        task = Task { [weak self] in
            await self?.answer(question: question, previous: previous)
        }
    }

    private func answer(question: String, previous: [ChatMessage]) async {
        let retrieval = await knowledge.retrieve(question, store: store)
        guard !Task.isCancelled else { return }
        pendingCitations = retrieval.citations
        guard responder.isReady() else {
            deliverOffline(retrieval)
            return
        }
        let messages = ChatPrompt.buildTurnMessages(previous: previous, text: question,
                                                    facts: retrieval.facts, passages: retrieval.passages)
        do {
            let full = try await responder.stream(ChatPrompt.systemPrompt, messages) { [weak self] delta in
                guard let self, self.isResponding else { return }
                self.streamingText += delta
            }
            guard !Task.isCancelled, isResponding else { return }
            let content = (full.isEmpty ? streamingText : full).trimmingCharacters(in: .whitespacesAndNewlines)
            if content.isEmpty {
                fail(Self.emptyReplyMessage)
                return
            }
            appendAssistantMessage(content, citations: retrieval.citations)
            finishResponding()
            announce("Leafy replied.")
        } catch {
            guard !Task.isCancelled, isResponding else { return }
            handle(error, retrieval: retrieval)
        }
    }

    private func handle(_ error: Error, retrieval: ChatRetrieval) {
        if error is CancellationError { return finishResponding() }
        switch error as? AIServiceError {
        case .notConfigured?, .unavailable?:
            // No AI after all: still useful — answer from saved things.
            deliverOffline(retrieval)
        case .cancelled?:
            finishResponding()
        case let known?:
            fail(known.errorDescription ?? Self.failedMessage)
        case nil:
            fail(Self.failedMessage)
        }
    }

    private func deliverOffline(_ retrieval: ChatRetrieval) {
        appendAssistantMessage(ChatPrompt.offlineReply(hits: retrieval.hits), citations: retrieval.citations)
        finishResponding()
        announce("Leafy replied with what it found in your notes.")
    }

    private func fail(_ message: String) {
        errorMessage = message
        finishResponding()
        announce(message)
    }

    private func finishResponding() {
        isResponding = false
        streamingText = ""
        pendingCitations = []
        task = nil
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}
