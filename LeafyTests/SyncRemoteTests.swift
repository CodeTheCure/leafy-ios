import Foundation
import LeafySync
import Supabase
import Testing
@testable import Leafy

/// The requests sync really sends, answered by a stand-in for the network.
@Suite("Sync requests", .serialized)
@MainActor
struct SyncRemoteTests {
    private static let userId = "7f2c1e9a-3b4d-4e5f-8a9b-0c1d2e3f4a5b"
    private static let config = SyncConfig(url: URL(string: "https://project.example.test")!, anonKey: "public-key")
    private static let row = """
    [{"id":"n1","collection":"notes","nonce":"AAAAAAAAAAAAAAAA","ct":"AAAA","schema_version":1,\
    "modified_at":1800000000000,"device_id":"mac","deleted":false,"seq":7}]
    """

    private func makeRemote(token: @escaping () async throws -> String = { "person-token" }) -> SyncSupabaseRemote {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubNetwork.self]
        let client = SupabaseClient(supabaseURL: Self.config.url, supabaseKey: Self.config.anonKey)
        return SyncSupabaseRemote(client: client, config: Self.config, session: URLSession(configuration: configuration),
                                  accessToken: token)
    }

    @Test func pullAsksForTheNextRowsAsTheSignedInPerson() async throws {
        StubNetwork.answer(status: 200, body: Data(Self.row.utf8))

        let rows = try await makeRemote().pull(userId: Self.userId, after: 6, limit: 5)

        #expect(rows.map(\.id) == ["n1"])
        #expect(rows.first?.seq == 7)
        let request = try #require(StubNetwork.requests.first)
        let url = try #require(request.url)
        #expect(url.path() == "/rest/v1/records")
        let query = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .map { ($0.name, $0.value ?? "") })
        #expect(query["user_id"] == "eq.\(Self.userId)")
        #expect(query["seq"] == "gt.6")
        #expect(query["order"]?.hasPrefix("seq.asc") == true)
        #expect(query["limit"] == "5")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer person-token")
        #expect(request.value(forHTTPHeaderField: "apikey") == "public-key")
    }

    @Test func pushSendsItemsAndReadsTheRowsThatWon() async throws {
        StubNetwork.answer(status: 200, body: Data(Self.row.utf8))
        let item = SyncPushItem(id: "n1", collection: "notes", nonce: "AAAAAAAAAAAAAAAA", ct: "AAAA",
                                modifiedAt: 1_800_000_000_000, deviceId: "phone", deleted: false)

        let rows = try await makeRemote().push([item])

        #expect(rows.map(\.id) == ["n1"])
        let request = try #require(StubNetwork.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/rest/v1/rpc/push_records")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer person-token")
        let body = try #require(try JSONSerialization.jsonObject(with: StubNetwork.lastBody) as? [String: Any])
        let items = try #require(body["items"] as? [[String: Any]])
        #expect(items.first?["id"] as? String == "n1")
        #expect(items.first?["modified_at"] as? Int == 1_800_000_000_000)
    }

    @Test func aPageOverTheLimitIsTooLargeAndAskedForOnce() async throws {
        StubNetwork.answer(status: 200, body: Data(repeating: 0x20, count: LeafySync.maxPageBytes + 1))

        await #expect(throws: SyncRemoteError.tooLarge) { try await makeRemote().pull(userId: Self.userId, after: 0, limit: 500) }

        #expect(StubNetwork.requests.count == 1)
    }

    @Test func aRequestTheServerFindsTooLargeIsTooLarge() async throws {
        StubNetwork.answer(status: 413, body: Data(#"{"message":"Request size limit exceeded"}"#.utf8))

        await #expect(throws: SyncRemoteError.tooLarge) { try await makeRemote().pull(userId: Self.userId, after: 0, limit: 500) }
    }

    @Test func aDatabaseTimeoutIsTooLargeButOtherRefusalsAreNot() async throws {
        StubNetwork.answer(status: 500, body: Data(#"{"code":"57014","message":"canceling statement due to statement timeout"}"#.utf8))
        await #expect(throws: SyncRemoteError.tooLarge) { try await makeRemote().pull(userId: Self.userId, after: 0, limit: 500) }

        StubNetwork.answer(status: 403, body: Data(#"{"code":"42501","message":"permission denied"}"#.utf8))
        await #expect(throws: PostgrestError.self) { try await makeRemote().pull(userId: Self.userId, after: 0, limit: 500) }
    }

    @Test func nothingIsSentWhenNobodyIsSignedIn() async throws {
        struct SignedOut: Error {}
        StubNetwork.answer(status: 200, body: Data("[]".utf8))

        await #expect(throws: SignedOut.self) {
            try await makeRemote(token: { throw SignedOut() }).pull(userId: Self.userId, after: 0, limit: 500)
        }

        #expect(StubNetwork.requests.isEmpty)
    }
}

/// Answers every request with one prepared response.
private final class StubNetwork: URLProtocol {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var response: (status: Int, body: Data) = (200, Data())
    private nonisolated(unsafe) static var seen: [URLRequest] = []
    private nonisolated(unsafe) static var body = Data()

    static var requests: [URLRequest] { lock.withLock { seen } }
    static var lastBody: Data { lock.withLock { body } }

    static func answer(status: Int, body answer: Data) {
        lock.withLock {
            response = (status, answer)
            seen = []
            body = Data()
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let sent = request.httpBody ?? request.httpBodyStream.map(Self.read) ?? Data()
        let answer = Self.lock.withLock {
            Self.seen.append(request)
            Self.body = sent
            return Self.response
        }
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1",
                                             headerFields: ["Content-Type": "application/json"]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        return data
    }
}
