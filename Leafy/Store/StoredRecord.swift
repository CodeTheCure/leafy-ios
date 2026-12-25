import Foundation
import SwiftData

/// One synced item in SwiftData. The raw JSON column keeps every field — including ones this
/// version doesn't know about — so nothing is lost on round-trip (docs/MOBILE.md "Storage").
/// Typed values (`Note`, `Medication`, …) are decoded from `json` by `LeafyStore`.
@Model
final class StoredRecord {
    /// The record's own id (unique across collections, like the server's primary key).
    @Attribute(.unique) var id: String
    /// Wire collection name (`SyncCollection.rawValue`).
    var collection: String
    /// UTF-8 JSON of the item, or `{}` for a tombstone.
    @Attribute(.externalStorage) var json: Data
    /// Last edit, editing device's clock in epoch ms.
    var modifiedAt: Int64
    var deviceId: String
    /// Tombstone flag. (Not named `deleted`: that name collides with Core Data's `isDeleted`
    /// and never persists as true in SwiftData.)
    var isTombstone: Bool = false
    /// Changed here and not yet accepted by the server.
    var pendingPush: Bool
    /// Too large to sync (> 1.5 MB plaintext); stays on this device.
    var localOnly: Bool

    init(id: String, collection: String, json: Data, modifiedAt: Int64, deviceId: String,
         deleted: Bool = false, pendingPush: Bool = true, localOnly: Bool = false) {
        self.id = id
        self.collection = collection
        self.json = json
        self.modifiedAt = modifiedAt
        self.deviceId = deviceId
        self.isTombstone = deleted
        self.pendingPush = pendingPush
        self.localOnly = localOnly
    }
}
