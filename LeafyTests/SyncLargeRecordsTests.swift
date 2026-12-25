import Foundation
import LeafyCore
import LeafySync
import Supabase
import Testing
@testable import Leafy

/// Accounts with many very large records: uploads split by size, downloads retried in smaller pages.
@Suite("Sync — very large records")
@MainActor
struct SyncLargeRecordsTests {
    private static let heavy = String(repeating: "y", count: 60_000)

    private func notes(_ count: Int, prefix: String = "n", body: String = "Short") -> [Note] {
        (0..<count).map { Note(id: "\(prefix)-\($0)", title: "Note \($0)", body: body) }
    }

    /// The only records that really get this big.
    private func documents(_ count: Int, characters: Int = 1_400_000) -> [LeafyDocument] {
        let text = String(repeating: "x", count: characters)
        return (0..<count).map { LeafyDocument(id: "doc-\($0)", name: "Document \($0)", kind: .text, text: text) }
    }

    // MARK: - Uploads

    @Test func uploadsAreSplitBySizeAndEveryDocumentArrives() async throws {
        let server = SyncFakeServer()
        let phone = SyncTestDevice(server: server)
        phone.store.saveAll(documents(7))

        let report = try await phone.sync()

        #expect(server.pushCalls.map(\.count) == [2, 2, 2, 1])
        #expect(report.pushed == 7)
        #expect(server.rows.count == 7)
        #expect(phone.store.pendingCount == 0)
    }

    @Test func waitingRecordsStopAtTheSizeLimitButNeverAtNone() {
        let store = LeafyStore(inMemory: true)
        store.saveAll(notes(3, body: Self.heavy))

        #expect(store.pendingRecords(limit: 200, maxBytes: 130_000).count == 2)
        #expect(store.pendingRecords(limit: 200, maxBytes: 10).count == 1)
        #expect(store.pendingRecords(limit: 200).count == 3)
    }

    @Test func fewerRecordsAreSentWhenTheServerSaysTooLarge() async throws {
        let server = SyncFakeServer()
        server.maxPushItems = 30
        let phone = SyncTestDevice(server: server)
        phone.store.saveAll(notes(120))

        let report = try await phone.sync()

        #expect(server.pushCalls.map(\.count) == [120, 60, 30, 30, 30, 30])
        #expect(report.pushed == 120)
        #expect(phone.store.pendingCount == 0)
    }

    @Test func aSingleRefusedRecordStaysWaitingInsteadOfBeingTriedForever() async throws {
        let server = SyncFakeServer()
        server.maxPushItems = 0
        let phone = SyncTestDevice(server: server)
        phone.store.saveAll(notes(3))

        await #expect(throws: SyncRemoteError.tooLarge) { try await phone.sync() }

        #expect(server.pushCalls.map(\.count) == [3, 1])
        #expect(phone.store.pendingCount == 3)
    }

    @Test func manySmallUploadsDoNotCutASyncShort() async throws {
        let server = SyncFakeServer()
        server.maxPushItems = 1
        let phone = SyncTestDevice(server: server)
        phone.store.saveAll(notes(120))

        try await phone.sync()

        #expect(server.rows.count == 120)
        #expect(phone.store.pendingCount == 0)
    }

    // MARK: - Downloads

    @Test func aPageThatIsTooLargeIsAskedForAgainWithFewerRows() async throws {
        let server = SyncFakeServer()
        let mac = SyncTestDevice(server: server)
        mac.store.saveAll(notes(12, body: String(repeating: "y", count: 100_000)))
        try await mac.sync()
        let phone = SyncTestDevice(server: server)
        server.startCountingPulls(maxPageCharacters: 1_000_000)

        let report = try await phone.sync()

        #expect(server.pullLimits == [500, 5, 5, 5])
        #expect(server.pullCursors.prefix(2).allSatisfy { $0 == 0 })
        #expect(report.pulled == 12)
        #expect(phone.store.notes.count == 12)
    }

    @Test func pagesGrowBackOnceRecordsAreSmall() async throws {
        let server = SyncFakeServer()
        let mac = SyncTestDevice(server: server)
        mac.store.saveAll(notes(10, prefix: "big", body: String(repeating: "y", count: 100_000)))
        try await mac.sync()
        mac.store.saveAll(notes(700, prefix: "small"))
        try await mac.sync()
        let phone = SyncTestDevice(server: server)
        server.startCountingPulls(maxPageCharacters: 1_000_000)

        try await phone.sync()

        #expect(server.pullLimits == [500, 5, 5, 5, 50, 500, 500])
        #expect(phone.store.notes.count == 710)
    }

    @Test func oneRecordThatIsTooLargeStopsTheSyncAtItsPlace() async throws {
        let server = SyncFakeServer()
        let mac = SyncTestDevice(server: server)
        mac.store.saveAll(notes(1, prefix: "small"))
        try await mac.sync()
        mac.store.saveAll(notes(1, prefix: "big", body: Self.heavy))
        try await mac.sync()
        let phone = SyncTestDevice(server: server)
        server.startCountingPulls(maxPageCharacters: 10_000)

        await #expect(throws: SyncRemoteError.tooLarge) { try await phone.sync() }

        #expect(server.pullLimits == [500, 5, 1, 10, 5, 1])
        #expect(phone.store.notes.map(\.id) == ["small-0"])
        #expect(phone.defaults.cursor(for: SyncTestDevice.userId) == server.rows["small-0"]?.seq)
    }

    @Test func aLostConnectionIsNotTriedAgainWithSmallerPages() async throws {
        let server = SyncFakeServer()
        let phone = SyncTestDevice(server: server)
        server.startCountingPulls()
        server.isUnreachable = true

        await #expect(throws: SyncFakeServer.Offline.self) { try await phone.sync() }

        #expect(server.pullLimits == [500])
    }

    @Test func sixtyVeryLargeDocumentsReachAnotherPhone() async throws {
        let server = SyncFakeServer()
        let first = SyncTestDevice(server: server)
        first.store.saveAll(documents(60))
        try await first.sync()
        let second = SyncTestDevice(server: server)
        server.startCountingPulls(maxPageCharacters: LeafySync.maxPageBytes)

        let report = try await second.sync()

        #expect(server.pushCalls.allSatisfy { $0.count <= 2 })
        #expect(server.pullLimits.first == 500)
        #expect(server.pullLimits.dropFirst().allSatisfy { $0 == 5 })
        #expect(report.pulled == 60)
        #expect(second.store.documents.count == 60)
    }

    // MARK: - Reading answers

    private func fileRequest(bytes: Int) throws -> URLRequest {
        let url = FileManager.default.temporaryDirectory.appending(path: "leafy-page-\(UUID().uuidString)")
        try Data(repeating: 0x78, count: bytes).write(to: url)
        return URLRequest(url: url)
    }

    @Test func anAnswerUpToTheLimitIsReadWhole() async throws {
        let request = try fileRequest(bytes: 1_000)
        defer { try? FileManager.default.removeItem(at: request.url!) }

        let (data, _) = try await SyncBoundedFetch.data(for: request, limit: 1_000)

        #expect(data == Data(repeating: 0x78, count: 1_000))
    }

    @Test func aLongerAnswerIsReportedAsTooLarge() async throws {
        let request = try fileRequest(bytes: 1_001)
        defer { try? FileManager.default.removeItem(at: request.url!) }

        let (data, response) = try await SyncBoundedFetch.data(for: request, limit: 1_000)

        #expect(data.isEmpty)
        #expect((response as? HTTPURLResponse)?.statusCode == 413)
    }

    @Test func tooLargeAnswersAreRecognizedAndNotRetried() async throws {
        let calls = LockedCounter()
        let client = PostgrestClient(url: URL(string: "https://example.test/rest/v1")!, fetch: { request in
            calls.increment()
            return SyncBoundedFetch.tooLarge(request)
        })

        let error = await #expect(throws: (any Error).self) { try await client.from("records").select().execute() }

        #expect(calls.value == 1)
        #expect(SyncSupabaseRemote.isTooLarge(try #require(error)))
        #expect(SyncSupabaseRemote.isTooLarge(PostgrestError(code: "57014", message: "statement timeout")))
        #expect(!SyncSupabaseRemote.isTooLarge(PostgrestError(code: "42501", message: "not signed in")))
        #expect(!SyncSupabaseRemote.isTooLarge(URLError(.networkConnectionLost)))
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
