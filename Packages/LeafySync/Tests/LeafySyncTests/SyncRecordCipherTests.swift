import Foundation
import LeafyCore
import LeafySync
import Testing

@Suite("Record sealing and opening")
struct SyncRecordCipherTests {
    private let userId = "7f2c1e9a-3b4d-4e5f-8a9b-0c1d2e3f4a5b"

    private func cipher(_ dataKey: SyncDataKey? = nil, userId: String? = nil) throws -> SyncRecordCipher {
        SyncRecordCipher(userId: userId ?? self.userId, dataKey: try dataKey ?? SyncDataKey(rawBytes: Data(repeating: 7, count: 32)))
    }

    private func note(id: String = "note-1", json: String = #"{"id":"note-1","title":"Hi","extra":{"keep":true}}"#,
                      deleted: Bool = false) -> SyncPlainRecord {
        SyncPlainRecord(id: id, collection: .notes, json: Data(json.utf8), modifiedAt: 1_700_000_000_000,
                        deviceId: "dev-a", deleted: deleted)
    }

    private func row(from item: SyncPushItem, seq: Int64 = 1) -> SyncRecordRow { SyncRecordRow(item: item, seq: seq) }

    @Test func roundTripPreservesTheExactJSONIncludingUnknownFields() throws {
        let sealer = try cipher()
        let plain = note()
        let opened = try sealer.open(row(from: sealer.seal(plain)))
        #expect(opened == plain)
    }

    @Test func everySealUsesAFreshNonce() throws {
        let sealer = try cipher()
        let first = try sealer.seal(note())
        let second = try sealer.seal(note())
        #expect(first.nonce != second.nonce)
        #expect(first.ct != second.ct)
        #expect(try SyncCrypto.decodeBase64(first.nonce, field: "nonce").count == 12)
    }

    @Test func tamperedAADFailsToOpen() throws {
        let item = try cipher().seal(note())
        let otherUser = try cipher(userId: "00000000-0000-0000-0000-000000000001")
        #expect(throws: SyncRecordError.undecryptable) { try otherUser.open(row(from: item)) }
    }

    @Test func rowsCannotBeSwappedBetweenIdsOrCollections() throws {
        let sealer = try cipher()
        let item = try sealer.seal(note())
        var swappedId = row(from: item)
        swappedId.id = "note-2"
        #expect(throws: SyncRecordError.undecryptable) { try sealer.open(swappedId) }
        var swappedCollection = row(from: item)
        swappedCollection.collection = "facts"
        #expect(throws: SyncRecordError.undecryptable) { try sealer.open(swappedCollection) }
    }

    @Test func theServerCannotChangeAVersionOrMarkARecordDeleted() throws {
        let sealer = try cipher()
        let item = try sealer.seal(note())
        var newer = row(from: item)
        newer.modifiedAt += 60_000
        var fromElsewhere = row(from: item)
        fromElsewhere.deviceId = "dev-b"
        var erased = row(from: item)
        erased.deleted = true
        var revived = row(from: try sealer.seal(note(deleted: true)))
        revived.deleted = false
        for changed in [newer, fromElsewhere, erased, revived] {
            #expect(throws: SyncRecordError.undecryptable) { try sealer.open(changed) }
        }
    }

    @Test func anEmptyRecordThatIsNotADeletionIsRefused() throws {
        let sealer = try cipher()
        let item = try sealer.seal(note(json: "{}"))
        #expect(throws: SyncRecordError.malformed("deleted")) { try sealer.open(row(from: item)) }
    }

    @Test func tamperedCiphertextFailsToOpen() throws {
        let sealer = try cipher()
        var tampered = row(from: try sealer.seal(note()))
        var bytes = try SyncCrypto.decodeBase64(tampered.ct, field: "ct")
        bytes[bytes.startIndex] ^= 0x01
        tampered.ct = SyncCrypto.base64(bytes)
        #expect(throws: SyncRecordError.undecryptable) { try sealer.open(tampered) }
    }

    @Test func wrongDataKeyFailsToOpen() throws {
        let item = try cipher().seal(note())
        let other = try cipher(SyncDataKey(rawBytes: Data(repeating: 9, count: 32)))
        #expect(throws: SyncRecordError.undecryptable) { try other.open(row(from: item)) }
    }

    @Test func tombstonesEncryptAnEmptyObject() throws {
        let sealer = try cipher()
        let item = try sealer.seal(note(deleted: true))
        #expect(item.deleted)
        let nonce = try SyncCrypto.decodeBase64(item.nonce, field: "nonce")
        let raw = try SyncCrypto.open(SyncCrypto.decodeBase64(item.ct, field: "ct"), key: SyncDataKey(rawBytes: Data(repeating: 7, count: 32)).symmetricKey,
                                      nonce: nonce, aad: LeafySync.recordAAD(userId: userId, collection: "notes", id: "note-1",
                                                                                     modifiedAt: 1_700_000_000_000, deviceId: "dev-a", deleted: true))
        #expect(raw == Data("{}".utf8))
        let opened = try sealer.open(row(from: item))
        #expect(opened.deleted)
        #expect(opened.json == RecordCodec.emptyObject)
    }

    @Test func sealRejectsIdsTheServerCannotStore() throws {
        let sealer = try cipher()
        #expect(throws: SyncRecordError.invalidId("has space")) { try sealer.seal(note(id: "has space")) }
        #expect(throws: SyncRecordError.self) { try sealer.seal(note(id: String(repeating: "a", count: 65))) }
        #expect(throws: SyncRecordError.self) { try sealer.seal(note(id: "")) }
        #expect(throws: SyncRecordError.self) { try sealer.seal(note(id: "ünicode")) }
    }

    @Test func idPatternMatchesTheServer() {
        #expect(LeafySync.isValidRecordId("0b8f4d2e-6a1c-4f3b-9e7d-5c2a1b0f9e8d"))
        #expect(LeafySync.isValidRecordId("secret:anthropic"))
        #expect(LeafySync.isValidRecordId("profile"))
        #expect(LeafySync.isValidRecordId("k3x_9z"))
        #expect(LeafySync.isValidRecordId(String(repeating: "a", count: 64)))
        #expect(!LeafySync.isValidRecordId("a/b"))
        #expect(!LeafySync.isValidRecordId("a.b"))
    }

    @Test func sealRejectsPlaintextOverTheLimit() throws {
        let big = "{\"id\":\"doc\",\"text\":\"" + String(repeating: "x", count: 1_500_001) + "\"}"
        #expect(throws: SyncRecordError.self) { try cipher().seal(note(id: "doc", json: big)) }
    }

    @Test func unknownCollectionsAreIgnorable() throws {
        let sealer = try cipher()
        var unknown = row(from: try sealer.seal(note()))
        unknown.collection = "future_things"
        do {
            _ = try sealer.open(unknown)
            Issue.record("Expected unknown collection to throw")
        } catch let error as SyncRecordError {
            #expect(error == .unknownCollection("future_things"))
            #expect(error.isIgnorable)
        }
        #expect(!SyncRecordError.undecryptable.isIgnorable)
    }

    @Test func nonObjectPlaintextIsRejected() throws {
        let sealer = try cipher()
        let item = try sealer.seal(note(json: "[1,2,3]"))
        #expect(throws: SyncRecordError.notAJSONObject) { try sealer.open(row(from: item)) }
    }

    @Test func malformedNonceIsRejected() throws {
        let sealer = try cipher()
        var bad = row(from: try sealer.seal(note()))
        bad.nonce = SyncCrypto.base64(Data(repeating: 1, count: 8))
        #expect(throws: SyncRecordError.malformed("nonce")) { try sealer.open(bad) }
    }

    @Test func secretsSealLikeEveryOtherCollection() throws {
        let sealer = try cipher()
        let json = try RecordCodec.encode(SecretRecord(providerId: "groq", value: "test-value"), preserving: nil)
        let plain = SyncPlainRecord(id: "secret:groq", collection: .secrets, json: json, modifiedAt: 5, deviceId: "d", deleted: false)
        let item = try sealer.seal(plain)
        #expect(item.collection == "secrets")
        #expect(!item.ct.contains("test-value"))
        #expect(try sealer.open(row(from: item)) == plain)
    }
}

@Suite("Wire shapes")
struct SyncWireTests {
    @Test func pushItemsEncodeSnakeCaseForPushRecords() throws {
        let item = SyncPushItem(id: "a", collection: "notes", nonce: "n", ct: "c", modifiedAt: 42, deviceId: "d", deleted: true)
        let data = try JSONEncoder().encode(SyncPushParams(items: [item]))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let first = try #require((object["items"] as? [[String: Any]])?.first)
        #expect(Set(first.keys) == ["id", "collection", "nonce", "ct", "schema_version", "modified_at", "device_id", "deleted"])
        #expect(first["modified_at"] as? Int == 42)
        #expect(first["schema_version"] as? Int == 1)
        #expect(first["deleted"] as? Bool == true)
    }

    @Test func recordRowsDecodeFromPostgrestJSON() throws {
        let json = """
        [{"user_id":"u","id":"n1","collection":"notes","nonce":"bm9uY2U=","ct":"Y3Q=","schema_version":1,
          "modified_at":1795000000000,"device_id":"dev","deleted":false,"seq":17,"server_updated_at":"2026-11-26T15:00:00Z"},
         {"id":"n2","collection":"notes","nonce":"bm9uY2U=","ct":"Y3Q=","modified_at":"1795000000001","device_id":"dev","seq":"18"}]
        """
        let rows = try JSONDecoder().decode([SyncRecordRow].self, from: Data(json.utf8))
        #expect(rows.count == 2)
        #expect(rows[0].seq == 17)
        #expect(rows[0].modifiedAt == 1_795_000_000_000)
        #expect(rows[1].seq == 18)
        #expect(rows[1].deleted == false)
        #expect(rows[1].schemaVersion == 1)
    }

    @Test func keyVaultRowsUseSnakeCase() throws {
        let row = SyncKeyVaultRow(kekSalt: "s", wrapNonce: "n", wrappedDek: "w").addressed(to: "user-1")
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as? [String: Any])
        #expect(Set(object.keys) == ["user_id", "version", "kek_salt", "wrap_nonce", "wrapped_dek"])
        let decoded = try JSONDecoder().decode(SyncKeyVaultRow.self, from: Data(#"{"kek_salt":"s","wrap_nonce":"n","wrapped_dek":"w"}"#.utf8))
        #expect(decoded.version == 1)
        #expect(decoded.userId == nil)
    }
}
