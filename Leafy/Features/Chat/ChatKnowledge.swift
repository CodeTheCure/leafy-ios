import Foundation
import LeafyCore
import Observation

/// What one question retrieved from the person's saved things.
struct ChatRetrieval: Sendable {
    var hits: [KnowledgeHit]
    var facts: [Fact]

    static let empty = ChatRetrieval(hits: [], facts: [])

    var passages: [ChatPrompt.Passage] { ChatPrompt.passages(from: hits) }
    var citations: [Citation] { ChatPrompt.citations(for: hits) }
}

/// On-device retrieval for chat: a BM25 `KnowledgeIndex` over notes, facts, documents, the health
/// journal and history, rebuilt off the main thread whenever `store.revision` changes.
@MainActor
@Observable
final class ChatKnowledge {
    private(set) var sourceCount = 0
    @ObservationIgnored private var index: KnowledgeIndex?
    @ObservationIgnored private var builtRevision = -1
    @ObservationIgnored private var building: (revision: Int, task: Task<KnowledgeIndex, Never>)?

    /// Builds the index if the store changed since the last build.
    func refresh(store: LeafyStore) {
        _ = indexTask(store: store)
    }

    /// The index for the store as it is now (waits for a rebuild when needed).
    func currentIndex(store: LeafyStore) async -> KnowledgeIndex {
        if let index, builtRevision == store.revision { return index }
        return await indexTask(store: store).value
    }

    /// Top hits plus pinned/matching facts for `question`.
    func retrieve(_ question: String, store: LeafyStore) async -> ChatRetrieval {
        let index = await currentIndex(store: store)
        let hits = index.search(question, limit: ChatPrompt.contextHits, perSource: 2)
        let facts = ChatPrompt.relevantFacts(all: store.facts, hits: hits)
        return ChatRetrieval(hits: hits, facts: facts)
    }

    private func indexTask(store: LeafyStore) -> Task<KnowledgeIndex, Never> {
        let revision = store.revision
        if let building, building.revision == revision { return building.task }
        if let index, builtRevision == revision { return Task { index } }
        let notes = store.notes, facts = store.facts, documents = store.documents
        let symptoms = store.symptomLogs, medications = store.medications, appointments = store.appointments
        let history = store.history
        let task = Task.detached(priority: .userInitiated) {
            KnowledgeIndex(sources: KnowledgeSources.build(notes: notes, facts: facts, documents: documents,
                                                           symptoms: symptoms, medications: medications,
                                                           appointments: appointments, history: history))
        }
        building = (revision, task)
        Task { [weak self] in
            let built = await task.value
            guard let self, self.building?.revision == revision else { return }
            self.index = built
            self.builtRevision = revision
            self.sourceCount = built.sourceCount
            self.building = nil
        }
        return task
    }
}
