import Foundation
import LeafySync
import Supabase

/// Everything the sync engine and key manager need from the server. The app talks to Supabase;
/// tests use an in-memory fake with the same last-writer-wins rule as `push_records`.
protocol SyncRemote: AnyObject {
    /// The person's `key_vault` row, or nil on their first device.
    func fetchKeyVault(userId: String) async throws -> SyncKeyVaultRow?
    /// Inserts the first wrap. Fails if another device created one first.
    func createKeyVault(_ row: SyncKeyVaultRow, userId: String) async throws
    /// Replaces the wrap (a new recovery key for the same data key).
    func replaceKeyVault(_ row: SyncKeyVaultRow, userId: String) async throws
    /// `rpc('push_records', { items })`: returns the rows that were written. Like `pull`, throws
    /// `SyncRemoteError.tooLarge` when fewer rows might work.
    func push(_ items: [SyncPushItem]) async throws -> [SyncRecordRow]
    /// `select … where seq > cursor order by seq limit n`.
    func pull(userId: String, after cursor: Int64, limit: Int) async throws -> [SyncRecordRow]
    /// `rpc('delete_account')`: the signed-in account and everything synced to it.
    func deleteAccount() async throws
}

enum SyncRemoteError: Error, LocalizedError {
    case vaultNotUpdated
    /// The request or the answer is too large for the server or this iPhone.
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .vaultNotUpdated: return "Your recovery key couldn't be changed on the sync server. Try again."
        case .tooLarge: return "Something was too large to sync. Leafy will try again soon."
        }
    }
}

/// PostgREST calls against `public.key_vault`, `public.records` and `push_records` (RLS scopes
/// every call to the signed-in person).
final class SyncSupabaseRemote: SyncRemote {
    private let client: SupabaseClient
    /// Reads and writes `records` with a limit on how much of an answer is kept.
    private let records: PostgrestClient
    /// Postgres gave up on a statement: too many large rows for the time it allows.
    private static let statementTimeout = "57014"
    private static let recordColumns = "id,collection,nonce,ct,schema_version,modified_at,device_id,deleted,seq"
    private static let vaultColumns = "user_id,version,kek_salt,wrap_nonce,wrapped_dek"

    /// The signed-in person's token; throws when nobody is signed in.
    private let accessToken: () async throws -> String

    /// `session` and `accessToken` are replaced only by tests.
    init(client: SupabaseClient, config: SyncConfig, session: URLSession = .shared,
         accessToken: (() async throws -> String)? = nil) {
        self.client = client
        self.accessToken = accessToken ?? { try await client.auth.session.accessToken }
        records = PostgrestClient(url: config.url.appending(path: "rest/v1"), headers: ["apikey": config.anonKey],
                                  fetch: { try await SyncBoundedFetch.data(for: $0, limit: LeafySync.maxPageBytes, session: session) })
    }

    nonisolated static func isTooLarge(_ error: Error) -> Bool {
        if let http = error as? HTTPError { return http.response.statusCode == SyncBoundedFetch.tooLargeStatus }
        return (error as? PostgrestError)?.code == statementTimeout
    }

    /// Runs one `records` request as the signed-in person.
    private func rows(_ request: () throws -> PostgrestTransformBuilder) async throws -> [SyncRecordRow] {
        let token = try await accessToken()
        do {
            return try await request().setHeader(name: "Authorization", value: "Bearer \(token)").execute().value
        } catch where Self.isTooLarge(error) {
            throw SyncRemoteError.tooLarge
        }
    }

    func fetchKeyVault(userId: String) async throws -> SyncKeyVaultRow? {
        let rows: [SyncKeyVaultRow] = try await client.from("key_vault")
            .select(Self.vaultColumns)
            .eq("user_id", value: userId)
            .limit(1)
            .execute()
            .value
        return rows.first
    }

    func createKeyVault(_ row: SyncKeyVaultRow, userId: String) async throws {
        try await client.from("key_vault")
            .insert(row.addressed(to: userId), returning: .minimal)
            .execute()
    }

    func replaceKeyVault(_ row: SyncKeyVaultRow, userId: String) async throws {
        let update = SyncKeyVaultUpdate(version: row.version, kekSalt: row.kekSalt, wrapNonce: row.wrapNonce,
                                        wrappedDek: row.wrappedDek, updatedAt: Date())
        let updated: [SyncKeyVaultRow] = try await client.from("key_vault")
            .update(update, returning: .representation)
            .eq("user_id", value: userId)
            .select(Self.vaultColumns)
            .execute()
            .value
        guard !updated.isEmpty else { throw SyncRemoteError.vaultNotUpdated }
    }

    func push(_ items: [SyncPushItem]) async throws -> [SyncRecordRow] {
        guard !items.isEmpty else { return [] }
        return try await rows {
            try records.rpc("push_records", params: SyncPushParams(items: items)).select(Self.recordColumns)
        }
    }

    func pull(userId: String, after cursor: Int64, limit: Int) async throws -> [SyncRecordRow] {
        try await rows {
            records.from("records")
                .select(Self.recordColumns)
                .eq("user_id", value: userId)
                .gt("seq", value: String(cursor))
                .order("seq", ascending: true)
                .limit(limit)
        }
    }
}

extension SyncSupabaseRemote {
    func deleteAccount() async throws {
        try await client.rpc("delete_account").execute()
    }
}

/// The `key_vault` columns a rotation changes.
private struct SyncKeyVaultUpdate: Encodable {
    var version: Int
    var kekSalt: String
    var wrapNonce: String
    var wrappedDek: String
    var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case version
        case kekSalt = "kek_salt"
        case wrapNonce = "wrap_nonce"
        case wrappedDek = "wrapped_dek"
        case updatedAt = "updated_at"
    }
}
