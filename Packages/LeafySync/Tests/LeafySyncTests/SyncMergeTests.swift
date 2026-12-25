import Foundation
import LeafyCore
import LeafySync
import Testing

@Suite("Page size")
struct SyncPageSizeTests {
    private func row(characters: Int) -> SyncRecordRow {
        SyncRecordRow(id: "n", collection: "notes", nonce: "", ct: String(repeating: "x", count: characters), modifiedAt: 1,
                      deviceId: "d", deleted: false, seq: 1)
    }

    @Test func shrinksToAFewRowsThenOneThenGivesUp() {
        let small = SyncPageSize().smaller
        #expect(small?.rows == 5)
        #expect(small?.smaller?.rows == 1)
        #expect(small?.smaller?.smaller == nil)
    }

    @Test func growsBackOnlyAfterLightPages() {
        let small = SyncPageSize(rows: 5)
        #expect(small.next(after: [row(characters: 500_001)]).rows == 5)
        #expect(small.next(after: [row(characters: 500_000)]).rows == 50)
        #expect(SyncPageSize(rows: 50).next(after: []).rows == 500)
        #expect(SyncPageSize().next(after: []).rows == 500)
    }

    @Test func aSmallPageOfTheLargestRecordsFitsTheLimit() {
        let overhead = 1_000
        let rows = SyncPageSize().smaller?.rows ?? .max
        #expect(rows <= LeafySync.maxPageBytes / (LeafySync.maxCiphertextCharacters + overhead))
    }
}

@Suite("Batching and cursor")
struct SyncBatchingTests {
    @Test func pushBatchesHoldAtMost200() {
        let batches = SyncBatching.batches(Array(0..<450))
        #expect(batches.map(\.count) == [200, 200, 50])
        #expect(batches.flatMap { $0 } == Array(0..<450))
        #expect(SyncBatching.batches([Int]()).isEmpty)
        #expect(SyncBatching.batches(Array(0..<200)).count == 1)
    }

    @Test func cursorIsMaxSeqAndNeverMovesBack() {
        let rows = [17, 3, 42, 8].map { SyncRecordRow(id: "r\($0)", collection: "notes", nonce: "", ct: "", modifiedAt: 1, deviceId: "d", deleted: false, seq: Int64($0)) }
        #expect(SyncBatching.nextCursor(current: 0, rows: rows) == 42)
        #expect(SyncBatching.nextCursor(current: 100, rows: rows) == 100)
        #expect(SyncBatching.nextCursor(current: 5, rows: []) == 5)
    }

    @Test func pagingStopsOnAShortOrEmptyPage() {
        #expect(SyncBatching.hasMorePages(lastPageCount: 500))
        #expect(!SyncBatching.hasMorePages(lastPageCount: 499))
        #expect(!SyncBatching.hasMorePages(lastPageCount: 0))
    }

    @Test func pushOutcomeSplitsAcceptedFromSuperseded() {
        let sent = ["a", "b", "c"].enumerated().map { index, id in
            SyncPushItem(id: id, collection: "notes", nonce: "n", ct: "c", modifiedAt: Int64(100 + index), deviceId: "d", deleted: false)
        }
        let returned = [SyncRecordRow(item: sent[0], seq: 9), SyncRecordRow(item: sent[2], seq: 10)]
        let outcome = SyncPushOutcome(sent: sent, returned: returned)
        #expect(outcome.accepted == ["a": 100, "c": 102])
        #expect(outcome.superseded == ["b"])
    }
}

@Suite("Merge rules")
struct SyncMergeTests {
    private func version(_ millis: Int64, _ device: String) -> RecordVersion { RecordVersion(modifiedAt: millis, deviceId: device) }

    @Test func newerRemoteWinsOlderAndEqualKeepLocal() {
        #expect(SyncMerge.decide(remoteCollection: "notes", remote: version(200, "a"), local: version(100, "z")) == .applyRemote)
        #expect(SyncMerge.decide(remoteCollection: "notes", remote: version(100, "z"), local: version(200, "a")) == .keepLocal)
        #expect(SyncMerge.decide(remoteCollection: "notes", remote: version(100, "a"), local: version(100, "a")) == .keepLocal)
        #expect(SyncMerge.decide(remoteCollection: "facts", remote: version(1, "a"), local: nil) == .applyRemote)
    }

    @Test func tiesGoToTheLargerDeviceId() {
        #expect(SyncMerge.decide(remoteCollection: "notes", remote: version(100, "b"), local: version(100, "a")) == .applyRemote)
        #expect(SyncMerge.decide(remoteCollection: "notes", remote: version(100, "a"), local: version(100, "b")) == .keepLocal)
    }

    @Test func unknownCollectionsAreIgnored() {
        #expect(SyncMerge.decide(remoteCollection: "garden_beds", remote: version(999, "z"), local: nil) == .ignore)
    }

    @Test func serverRuleMatchesPushRecords() {
        #expect(SyncMerge.serverAccepts(incoming: version(1, "a"), incomingCollection: "notes", existing: nil))
        #expect(SyncMerge.serverAccepts(incoming: version(2, "a"), incomingCollection: "notes", existing: (version(1, "z"), "notes")))
        #expect(!SyncMerge.serverAccepts(incoming: version(1, "z"), incomingCollection: "notes", existing: (version(2, "a"), "notes")))
        #expect(SyncMerge.serverAccepts(incoming: version(2, "b"), incomingCollection: "notes", existing: (version(2, "a"), "notes")))
        #expect(!SyncMerge.serverAccepts(incoming: version(2, "a"), incomingCollection: "notes", existing: (version(2, "a"), "notes")))
        #expect(!SyncMerge.serverAccepts(incoming: version(9, "z"), incomingCollection: "facts", existing: (version(1, "a"), "notes")))
    }

    @Test func newestPerIdKeepsTheWinnerInFirstSeenOrder() {
        func record(_ id: String, _ millis: Int64, _ device: String) -> SyncPlainRecord {
            SyncPlainRecord(id: id, collection: .notes, json: Data("{}".utf8), modifiedAt: millis, deviceId: device, deleted: false)
        }
        let merged = SyncMerge.newestPerId([record("a", 1, "x"), record("b", 5, "x"), record("a", 3, "x"), record("a", 3, "w")])
        #expect(merged.map(\.id) == ["a", "b"])
        #expect(merged.first?.modifiedAt == 3)
        #expect(merged.first?.deviceId == "x")
    }
}
