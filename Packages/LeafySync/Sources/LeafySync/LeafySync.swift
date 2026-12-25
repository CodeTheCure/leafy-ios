import Foundation
import LeafyCore

/// Namespace and wire constants for Leafy's end-to-end encrypted sync (docs/SYNC.md).
public enum LeafySync {
    public static let kekInfo = "rivertide/kek/v1"
    public static let dekAADPrefix = "rivertide/dek/v1"
    public static let recordAADPrefix = "rivertide/rec/v2"
    public static let schemaVersion = 1
    /// `key_vault.version` — the wrap format written by this build.
    public static let keyVaultVersion = 1
    public static let pushBatchSize = 200
    /// Plaintext bytes in one upload; a larger record goes on its own.
    public static let pushBatchBytes = 4_000_000
    public static let pullPageSize = 500
    /// Longest answer kept in memory; longer pages are asked for again with fewer rows.
    public static let maxPageBytes = 16 * 1024 * 1024
    /// Max plaintext per synced record (docs/SYNC.md §4). Larger items stay local-only.
    public static let maxPlaintextBytes = RecordCodec.maxSyncedBytes
    /// The server's `records.ct` limit (base64 characters).
    public static let maxCiphertextCharacters = 2_800_000

    /// AAD for the wrapped data key: `rivertide/dek/v1|<user_id>`.
    public static func dekAAD(userId: String) -> Data {
        Data("\(dekAADPrefix)|\(userId)".utf8)
    }

    /// AAD binding a record's ciphertext to its row, its version and whether it is a deletion:
    /// `rivertide/rec/v2|<user_id>|<collection>|<id>|<modified_at>|<device_id>|<0 or 1>`. The server can't
    /// pass off an old copy as a newer one, or a live record as deleted.
    public static func recordAAD(userId: String, collection: String, id: String, modifiedAt: Int64, deviceId: String,
                                 deleted: Bool) -> Data {
        Data("\(recordAADPrefix)|\(userId)|\(collection)|\(id)|\(modifiedAt)|\(deviceId)|\(deleted ? 1 : 0)".utf8)
    }

    /// Whether `id` matches the server's `^[A-Za-z0-9:_-]{1,64}$`.
    public static func isValidRecordId(_ id: String) -> Bool {
        let bytes = Array(id.utf8)
        guard (1...64).contains(bytes.count) else { return false }
        return bytes.allSatisfy(isRecordIdByte)
    }

    private static func isRecordIdByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: ":"), UInt8(ascii: "_"), UInt8(ascii: "-"):
            return true
        default:
            return false
        }
    }
}
