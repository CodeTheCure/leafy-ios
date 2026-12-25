import Foundation
import Supabase

/// The sign-in session, kept like the other secrets: on this iPhone only, never in a backup that can
/// be restored to another phone (the SDK's own storage allows that).
struct SyncKeychainAuthStorage: AuthLocalStorage {
    private func account(_ key: String) -> String { "auth.\(key)" }

    func store(key: String, value: Data) throws {
        try KeychainStore.set(value, for: account(key))
    }

    func retrieve(key: String) throws -> Data? {
        KeychainStore.data(account(key))
    }

    func remove(key: String) throws {
        KeychainStore.remove(account(key))
    }
}
