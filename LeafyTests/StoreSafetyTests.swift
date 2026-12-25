import Foundation
@testable import Leafy
import LeafyCore
import Testing

@Suite("LeafyStore — nothing is lost or reported saved when it isn't")
@MainActor
struct StoreSafetyTests {
    /// A folder where the database file should be: SwiftData can't open it.
    private func blockedStoreURL() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("leafy-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func retentionForgetsHistoryOnThisPhoneOnly() {
        // Arrange
        let store = LeafyStore(inMemory: true)
        let now = Date()
        let old = HistoryItem(createdAt: now.addingTimeInterval(-100 * 86_400), raw: "Old", output: "")
        let recent = HistoryItem(createdAt: now.addingTimeInterval(-86_400), raw: "Recent", output: "")
        store.saveAll([old, recent])

        // Act
        store.pruneHistory(olderThanDays: 90, now: now)

        // Assert: gone here, and no "delete this" is waiting to be sent to the other devices.
        #expect(store.history.map(\.id) == [recent.id])
        #expect(store.pendingRecords().map(\.id) == [recent.id])
    }

    @Test func anEditMadeWhileAnOlderVersionWasLosingIsStillSent() throws {
        let store = LeafyStore(inMemory: true)
        var note = Note(id: "n1", title: "First", body: "")
        store.save(note)
        let inFlight = try #require(store.version(id: "n1")).modifiedAt
        note.title = "Edited while sending"
        store.save(note)

        store.markSuperseded(["n1": inFlight])
        #expect(store.pendingRecords().map(\.id) == ["n1"])

        store.markSuperseded(["n1": try #require(store.version(id: "n1")).modifiedAt])
        #expect(store.pendingRecords().isEmpty)
    }

    @Test func aStoreThatCannotOpenRefusesWritesAndSaysSo() throws {
        let url = try blockedStoreURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = LeafyStore(storage: .file(url))
        var messages: [String] = []
        store.onFailure = { messages.append($0) }

        #expect(!store.isAvailable)
        #expect(!store.save(Note(title: "Would vanish", body: "")))
        #expect(store.logDose(medicationId: "m1", scheduledFor: nil) == nil)
        #expect(store.notes.isEmpty && store.doseLogs.isEmpty)
        #expect(messages.count == 2)
        #expect(throws: LeafyStore.StoreError.self) { try store.applyRemote([]) }
    }

    @Test func aStoreOpensOnceTheProblemIsGone() throws {
        let url = try blockedStoreURL()
        let store = LeafyStore(storage: .file(url))
        #expect(!store.reopenIfNeeded())

        try FileManager.default.removeItem(at: url)
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(store.reopenIfNeeded())
        #expect(store.isAvailable)
        #expect(store.save(Note(title: "Kept", body: "")))
        #expect(LeafyStore(storage: .file(url)).notes.map(\.title) == ["Kept"])
    }

    @Test func aSuccessClearsAnEarlierFailure() throws {
        let url = try blockedStoreURL()
        let store = LeafyStore(storage: .file(url))
        store.save(Note(title: "Fails", body: ""))
        #expect(store.lastError != nil)
        try FileManager.default.removeItem(at: url)
        defer { try? FileManager.default.removeItem(at: url) }
        store.reopenIfNeeded()
        let fact = Fact(category: .goal, label: "Walk", value: "Daily")
        #expect(store.save(fact) && store.lastError == nil)
        #expect(store.delete(fact) && store.lastError == nil)
    }
}
