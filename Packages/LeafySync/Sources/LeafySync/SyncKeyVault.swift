import CryptoKit
import Foundation

/// Key-level failures with the exact words the person sees.
public enum SyncKeyError: Error, Equatable, Sendable, LocalizedError {
    /// GCM authentication failed while unwrapping: the recovery key is wrong (or the vault is damaged).
    case recoveryKeyMismatch
    /// The `key_vault` row isn't in a shape this build understands.
    case malformedVault(String)

    public static let mismatchMessage = "That recovery key doesn't match."

    public var errorDescription: String? {
        switch self {
        case .recoveryKeyMismatch: return Self.mismatchMessage
        case .malformedVault(let detail): return "Your saved key couldn't be read (\(detail))."
        }
    }
}

/// One `public.key_vault` row (snake_case on the wire). `user_id` is filled by the app on insert.
public struct SyncKeyVaultRow: Codable, Hashable, Sendable {
    public var userId: String?
    public var version: Int
    public var kekSalt: String
    public var wrapNonce: String
    public var wrappedDek: String

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case version
        case kekSalt = "kek_salt"
        case wrapNonce = "wrap_nonce"
        case wrappedDek = "wrapped_dek"
    }

    public init(userId: String? = nil, version: Int = LeafySync.keyVaultVersion, kekSalt: String, wrapNonce: String,
                wrappedDek: String) {
        self.userId = userId
        self.version = version
        self.kekSalt = kekSalt
        self.wrapNonce = wrapNonce
        self.wrappedDek = wrappedDek
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        userId = try container.decodeIfPresent(String.self, forKey: .userId)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? LeafySync.keyVaultVersion
        kekSalt = try container.decode(String.self, forKey: .kekSalt)
        wrapNonce = try container.decode(String.self, forKey: .wrapNonce)
        wrappedDek = try container.decode(String.self, forKey: .wrappedDek)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(userId, forKey: .userId)
        try container.encode(version, forKey: .version)
        try container.encode(kekSalt, forKey: .kekSalt)
        try container.encode(wrapNonce, forKey: .wrapNonce)
        try container.encode(wrappedDek, forKey: .wrappedDek)
    }

    /// The same wrap addressed to `userId` (for inserts).
    public func addressed(to userId: String) -> SyncKeyVaultRow {
        SyncKeyVaultRow(userId: userId, version: version, kekSalt: kekSalt, wrapNonce: wrapNonce, wrappedDek: wrappedDek)
    }
}

/// Wraps and unwraps the DEK with a recovery key (docs/SYNC.md §2).
public enum SyncKeyVault {
    /// KEK from a fresh random salt; DEK sealed under it with a fresh nonce and `rivertide/dek/v1|<user_id>`.
    public static func wrap(_ dataKey: SyncDataKey, recoveryKey: RecoveryKey, userId: String,
                            random: SyncRandom = .system) throws -> SyncKeyVaultRow {
        let salt = try random.bytes(SyncCrypto.saltLength)
        let nonce = try random.bytes(SyncCrypto.nonceLength)
        let kek = try SyncCrypto.deriveKEK(recoveryKey: recoveryKey, salt: salt)
        let sealed = try SyncCrypto.seal(dataKey.rawBytes, key: kek, nonce: nonce, aad: LeafySync.dekAAD(userId: userId))
        return SyncKeyVaultRow(kekSalt: SyncCrypto.base64(salt), wrapNonce: SyncCrypto.base64(nonce),
                               wrappedDek: SyncCrypto.base64(sealed))
    }

    /// Recovers the DEK. A wrong key (or a row wrapped for another user) throws `.recoveryKeyMismatch`.
    public static func unwrap(_ row: SyncKeyVaultRow, recoveryKey: RecoveryKey, userId: String) throws -> SyncDataKey {
        let salt: Data
        let nonce: Data
        let sealed: Data
        do {
            salt = try SyncCrypto.decodeBase64(row.kekSalt, field: "kek_salt")
            nonce = try SyncCrypto.decodeBase64(row.wrapNonce, field: "wrap_nonce")
            sealed = try SyncCrypto.decodeBase64(row.wrappedDek, field: "wrapped_dek")
        } catch {
            throw SyncKeyError.malformedVault(error.localizedDescription)
        }
        guard salt.count == SyncCrypto.saltLength else { throw SyncKeyError.malformedVault("salt length") }
        guard nonce.count == SyncCrypto.nonceLength else { throw SyncKeyError.malformedVault("nonce length") }
        let kek = try SyncCrypto.deriveKEK(recoveryKey: recoveryKey, salt: salt)
        let raw: Data
        do {
            raw = try SyncCrypto.open(sealed, key: kek, nonce: nonce, aad: LeafySync.dekAAD(userId: userId))
        } catch {
            throw SyncKeyError.recoveryKeyMismatch
        }
        do {
            return try SyncDataKey(rawBytes: raw)
        } catch {
            throw SyncKeyError.malformedVault("key length")
        }
    }
}
