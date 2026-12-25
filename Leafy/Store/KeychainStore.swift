import Foundation
import Security

/// Small Keychain wrapper. Items use `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` so they
/// never leave this iPhone (no iCloud Keychain, no backups) — docs/SYNC.md §2.
enum KeychainStore {
    static let service = "org.codethecure.leafy"

    /// Well-known accounts.
    enum Key {
        /// AI provider keys use the desktop provider ids so the `secrets` collection lines up.
        static let anthropic = "secret.anthropic"
        static let groq = "secret.groq"
        /// The sync data key (DEK), raw 32 bytes.
        static let dataKey = "sync.dek"
        static func provider(_ providerId: String) -> String { "secret.\(providerId)" }
    }

    enum KeychainError: LocalizedError {
        case unexpectedStatus(OSStatus)

        var errorDescription: String? {
            switch self {
            case .unexpectedStatus(let status): return "Keychain error \(status)."
            }
        }
    }

    private static func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func data(_ account: String) -> Data? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return status == errSecSuccess ? result as? Data : nil
    }

    static func string(_ account: String) -> String? {
        data(account).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func set(_ data: Data, for account: String) throws {
        let query = baseQuery(account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert.merge(attributes) { _, new in new }
            let added = SecItemAdd(insert as CFDictionary, nil)
            guard added == errSecSuccess else { throw KeychainError.unexpectedStatus(added) }
        } else if status != errSecSuccess {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    static func set(_ string: String, for account: String) throws {
        try set(Data(string.utf8), for: account)
    }

    static func remove(_ account: String) {
        SecItemDelete(baseQuery(account) as CFDictionary)
    }

    /// The Keychain outlives a deleted app. With no saved data here this is a new install, so an earlier
    /// owner's sign-in and keys are removed. Looking for the file works before the first unlock, too.
    static func removeLeftovers(storeURL: URL, remove: () -> Void = removeAll) {
        if !FileManager.default.fileExists(atPath: storeURL.path) { remove() }
    }

    /// Removes every Leafy item (used by "Delete everything").
    static func removeAll() {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        SecItemDelete(query as CFDictionary)
    }
}
