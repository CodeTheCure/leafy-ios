import CryptoKit
import Foundation
import Security

/// Low-level failures from the sync crypto. User-facing wording lives in the app.
public enum SyncCryptoError: Error, Equatable, Sendable, LocalizedError {
    case invalidKeyLength(Int)
    case invalidNonceLength(Int)
    case invalidSaltLength(Int)
    case invalidBase64(field: String)
    case ciphertextTooShort
    /// AES-GCM tag check failed: wrong key, wrong AAD or tampered bytes.
    case authenticationFailed
    case randomUnavailable

    public var errorDescription: String? {
        switch self {
        case .invalidKeyLength(let count): return "A sync key must be 32 bytes, not \(count)."
        case .invalidNonceLength(let count): return "A sync nonce must be 12 bytes, not \(count)."
        case .invalidSaltLength(let count): return "A key salt must be 16 bytes, not \(count)."
        case .invalidBase64(let field): return "The \(field) field isn't valid base64."
        case .ciphertextTooShort: return "The encrypted data is too short."
        case .authenticationFailed: return "The encrypted data couldn't be verified."
        case .randomUnavailable: return "Secure random bytes weren't available."
        }
    }
}

/// Where nonces, salts and keys come from. Production always uses `.system`; tests can pin values
/// to reproduce the published vectors byte for byte.
public struct SyncRandom: Sendable {
    private let generate: @Sendable (Int) throws -> Data

    public init(_ generate: @escaping @Sendable (Int) throws -> Data) {
        self.generate = generate
    }

    public func bytes(_ count: Int) throws -> Data {
        let data = try generate(count)
        guard data.count == count else { throw SyncCryptoError.randomUnavailable }
        return data
    }

    /// The operating system's CSPRNG (`SecRandomCopyBytes`).
    public static let system = SyncRandom { count in
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else { throw SyncCryptoError.randomUnavailable }
        return Data(bytes)
    }

    /// TESTS ONLY: returns the given bytes for each requested length (e.g. 16 → salt, 12 → nonce).
    /// Never use outside tests — reusing a nonce with the same key breaks AES-GCM.
    public static func fixedForTesting(_ valuesByLength: [Int: Data]) -> SyncRandom {
        SyncRandom { count in
            guard let value = valuesByLength[count] else { throw SyncCryptoError.randomUnavailable }
            return value
        }
    }
}

/// AES-256-GCM and HKDF-SHA256 exactly as docs/SYNC.md §2–3 describe.
public enum SyncCrypto {
    public static let keyLength = 32
    public static let nonceLength = 12
    public static let tagLength = 16
    public static let saltLength = 16

    /// KEK = HKDF-SHA256(ikm = recovery key bytes, salt, info = `rivertide/kek/v1`, L = 32).
    public static func deriveKEK(recoveryKey: RecoveryKey, salt: Data) throws -> SymmetricKey {
        guard salt.count == saltLength else { throw SyncCryptoError.invalidSaltLength(salt.count) }
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: recoveryKey.bytes),
            salt: salt,
            info: Data(LeafySync.kekInfo.utf8),
            outputByteCount: keyLength)
    }

    /// AES-256-GCM seal. Returns `ciphertext ‖ 16-byte tag`.
    public static func seal(_ plaintext: Data, key: SymmetricKey, nonce: Data, aad: Data) throws -> Data {
        guard key.bitCount == keyLength * 8 else { throw SyncCryptoError.invalidKeyLength(key.bitCount / 8) }
        guard nonce.count == nonceLength else { throw SyncCryptoError.invalidNonceLength(nonce.count) }
        let box = try AES.GCM.seal(plaintext, using: key, nonce: try AES.GCM.Nonce(data: nonce), authenticating: aad)
        return box.ciphertext + box.tag
    }

    /// AES-256-GCM open of `ciphertext ‖ tag`. Throws `.authenticationFailed` on any mismatch.
    public static func open(_ combined: Data, key: SymmetricKey, nonce: Data, aad: Data) throws -> Data {
        guard key.bitCount == keyLength * 8 else { throw SyncCryptoError.invalidKeyLength(key.bitCount / 8) }
        guard nonce.count == nonceLength else { throw SyncCryptoError.invalidNonceLength(nonce.count) }
        guard combined.count >= tagLength else { throw SyncCryptoError.ciphertextTooShort }
        let ciphertext = combined.prefix(combined.count - tagLength)
        let tag = combined.suffix(tagLength)
        do {
            let box = try AES.GCM.SealedBox(nonce: try AES.GCM.Nonce(data: nonce), ciphertext: ciphertext, tag: tag)
            return try AES.GCM.open(box, using: key, authenticating: aad)
        } catch {
            throw SyncCryptoError.authenticationFailed
        }
    }

    /// Standard base64 with padding (what Node's `Buffer.toString('base64')` writes).
    public static func base64(_ data: Data) -> String {
        data.base64EncodedString()
    }

    public static func decodeBase64(_ text: String, field: String) throws -> Data {
        guard let data = Data(base64Encoded: text) else { throw SyncCryptoError.invalidBase64(field: field) }
        return data
    }
}

/// The user's 256-bit data key (DEK). Lives only in the device's secure storage and, wrapped, in `key_vault`.
public struct SyncDataKey: Sendable, Equatable {
    public let rawBytes: Data

    public init(rawBytes: Data) throws {
        guard rawBytes.count == SyncCrypto.keyLength else { throw SyncCryptoError.invalidKeyLength(rawBytes.count) }
        self.rawBytes = rawBytes
    }

    public static func generate(random: SyncRandom = .system) throws -> SyncDataKey {
        try SyncDataKey(rawBytes: random.bytes(SyncCrypto.keyLength))
    }

    public var symmetricKey: SymmetricKey { SymmetricKey(data: rawBytes) }
}
