import Foundation
@testable import Leafy
import LeafyCore
import Testing

@Suite("LeafyStore — SwiftData persistence, tombstones and last-writer-wins")
@MainActor
struct StoreTests {
    @Test func saveUpdateAndDeleteWithTombstone() {
        let store = LeafyStore(inMemory: true)
        var note = Note(title: "First", body: "Body")
        store.save(note)
        #expect(store.notes.count == 1)
        note.title = "Renamed"
        store.save(note)
        #expect(store.notes.first?.title == "Renamed")
        store.delete(note)
        #expect(store.notes.isEmpty)
        let pending = store.pendingRecords()
        #expect(pending.count == 1)
        #expect(pending.first?.deleted == true)
        #expect(pending.first?.json == RecordCodec.emptyObject)
    }

    @Test func remoteNewerWinsOlderIsIgnored() throws {
        let store = LeafyStore(inMemory: true)
        let note = Note(id: "n1", title: "Local", body: "")
        store.save(note)
        let local = try #require(store.version(id: "n1"))
        var remoteNote = note
        remoteNote.title = "Remote newer"
        let newer = RemoteRecord(id: "n1", collection: .notes, json: try RecordCodec.encode(remoteNote, preserving: nil),
                                 modifiedAt: local.modifiedAt + 10, deviceId: "zzz", deleted: false)
        #expect(try store.applyRemote([newer]) == 1)
        #expect(store.notes.first?.title == "Remote newer")

        remoteNote.title = "Remote older"
        let older = RemoteRecord(id: "n1", collection: .notes, json: try RecordCodec.encode(remoteNote, preserving: nil),
                                 modifiedAt: local.modifiedAt - 10, deviceId: "zzz", deleted: false)
        #expect(try store.applyRemote([older]) == 0)
        #expect(store.notes.first?.title == "Remote newer")
    }

    @Test func serverRowsShowTheSameNowAsAfterARestart() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = LeafyStore.Storage.file(folder.appendingPathComponent("Leafy.store"))
        let store = LeafyStore(storage: file)
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        func note(_ id: String, _ title: String, days: Double) -> Note {
            Note(id: id, title: title, body: "", createdAt: day, updatedAt: day.addingTimeInterval(days * 86_400))
        }
        func row<T: LeafyRecord>(_ item: T, at time: Int64 = 9_000_000_000_000, deleted: Bool = false) throws -> RemoteRecord {
            RemoteRecord(id: item.id, collection: T.collection, json: try RecordCodec.encode(item, preserving: nil),
                         modifiedAt: time, deviceId: "mac", deleted: deleted)
        }
        store.saveAll([note("kept", "Kept", days: 1), note("changed", "Old", days: 2), note("removed", "Removed", days: 3)])

        try store.applyRemoteRows([
            row(note("changed", "First", days: 5)), row(note("changed", "Second", days: 0), at: 9_000_000_000_001),
            row(note("removed", "Removed", days: 3), deleted: true), row(note("new", "New", days: 4)),
            row(Fact(id: "f", category: .goal, label: "Walk", value: "Daily")),
            row(LeafyDocument(id: "d", name: "Letter", kind: .text, text: "Hello", createdAt: day)),
        ])

        #expect(store.notes.map(\.title) == ["New", "Kept", "Second"])
        let restarted = LeafyStore(storage: file)
        #expect(restarted.notes == store.notes)
        #expect(restarted.facts == store.facts && store.facts.count == 1)
        #expect(restarted.documents == store.documents && store.documents.count == 1)
    }

    @Test func tieBreaksOnLargerDeviceId() throws {
        let store = LeafyStore(inMemory: true)
        let json = try RecordCodec.encode(Note(id: "n2", title: "A", body: ""), preserving: nil)
        #expect(try store.applyRemote([RemoteRecord(id: "n2", collection: .notes, json: json, modifiedAt: 100, deviceId: "bbb", deleted: false)]) == 1)
        let loser = try RecordCodec.encode(Note(id: "n2", title: "Loser", body: ""), preserving: nil)
        #expect(try store.applyRemote([RemoteRecord(id: "n2", collection: .notes, json: loser, modifiedAt: 100, deviceId: "aaa", deleted: false)]) == 0)
        let winner = try RecordCodec.encode(Note(id: "n2", title: "Winner", body: ""), preserving: nil)
        #expect(try store.applyRemote([RemoteRecord(id: "n2", collection: .notes, json: winner, modifiedAt: 100, deviceId: "ccc", deleted: false)]) == 1)
        #expect(store.notes.first?.title == "Winner")
    }

    @Test func remoteTombstoneDeletesAndInvalidRowsAreSkipped() throws {
        let store = LeafyStore(inMemory: true)
        store.save(Fact(id: "f1", category: .goal, label: "Walk", value: "Daily"))
        let version = try #require(store.version(id: "f1"))
        let tombstone = RemoteRecord(id: "f1", collection: .facts, json: RecordCodec.emptyObject,
                                     modifiedAt: version.modifiedAt + 1, deviceId: "x", deleted: true)
        #expect(try store.applyRemote([tombstone]) == 1)
        #expect(store.facts.isEmpty)

        let garbage = RemoteRecord(id: "f2", collection: .facts, json: Data(#"{"nope":true}"#.utf8),
                                   modifiedAt: 1, deviceId: "x", deleted: false)
        #expect(try store.applyRemote([garbage]) == 0)
        let wrongCollection = RemoteRecord(id: "f1", collection: .notes, json: try RecordCodec.encode(Note(id: "f1", title: "x", body: ""), preserving: nil),
                                           modifiedAt: version.modifiedAt + 100, deviceId: "x", deleted: false)
        #expect(try store.applyRemote([wrongCollection]) == 0)
    }

    @Test func unknownFieldsSurviveALocalEdit() throws {
        let store = LeafyStore(inMemory: true)
        let json = Data(#"{"id":"n3","title":"From the Mac","body":"Hi","pinned":false,"source":"manual","createdAt":"2026-11-26T15:00:00.000Z","updatedAt":"2026-11-26T15:00:00.000Z","color":"green"}"#.utf8)
        try store.applyRemote([RemoteRecord(id: "n3", collection: .notes, json: json, modifiedAt: 5, deviceId: "mac", deleted: false)])
        var note = try #require(store.notes.first)
        note.body = "Edited on the phone"
        store.save(note)
        let pending = try #require(store.pendingRecords().first { $0.id == "n3" })
        let object = try #require(RecordCodec.object(from: pending.json))
        #expect(object["color"] as? String == "green")
        #expect(object["body"] as? String == "Edited on the phone")
    }

    @Test func markPushedKeepsRowsEditedSinceUpload() {
        let store = LeafyStore(inMemory: true)
        var note = Note(id: "n4", title: "v1", body: "")
        store.save(note)
        let first = store.pendingRecords().first { $0.id == "n4" }!
        note.title = "v2"
        store.save(note)
        store.markPushed(["n4": first.modifiedAt])
        #expect(store.pendingRecords().contains { $0.id == "n4" })
    }

    @Test func exportIncludesEveryCollectionAsRawJSON() throws {
        let store = LeafyStore(inMemory: true)
        SampleData.seed(store)
        let data = try store.exportJSON()
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let collections = try #require(object["collections"] as? [String: Any])
        #expect(collections["medications"] != nil)
        #expect(collections["symptom_logs"] != nil)
        #expect(collections["notes"] != nil)
        store.wipeLocal()
        #expect(store.notes.isEmpty && store.medications.isEmpty)
    }
}
