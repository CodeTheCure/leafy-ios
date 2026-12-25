import CryptoKit
import Foundation
import LeafySync
import Testing

@Suite("Sync crypto — docs/sync-test-vectors.json")
struct SyncVectorTests {
    @Test func kekDerivationMatchesTheVector() throws {
        let vectors = try SyncTestVectors.load()
        #expect(vectors.kek.info == LeafySync.kekInfo)
        let kek = try SyncCrypto.deriveKEK(recoveryKey: vectors.recoveryKeyValue(), salt: vectors.salt())
        let bytes = kek.withUnsafeBytes { Data($0) }
        #expect(bytes.hex == vectors.kek.hex)
    }

    @Test func aadStringsMatchTheVector() throws {
        let vectors = try SyncTestVectors.load()
        #expect(String(decoding: LeafySync.dekAAD(userId: vectors.userId), as: UTF8.self) == vectors.wrap.aad)
        let recordAAD = LeafySync.recordAAD(userId: vectors.userId, collection: vectors.record.collection, id: vectors.record.id,
                                            modifiedAt: vectors.record.modifiedAt, deviceId: vectors.record.deviceId,
                                            deleted: vectors.record.deleted)
        #expect(String(decoding: recordAAD, as: UTF8.self) == vectors.record.aad)
    }

    @Test func unwrappingTheVectorWrapGivesTheDEK() throws {
        let vectors = try SyncTestVectors.load()
        let dek = try SyncKeyVault.unwrap(vectors.vaultRow, recoveryKey: vectors.recoveryKeyValue(), userId: vectors.userId)
        #expect(dek.rawBytes.hex == vectors.dek.hex)
    }

    @Test func wrappingWithTheVectorSaltAndNonceReproducesTheCiphertext() throws {
        let vectors = try SyncTestVectors.load()
        let random = SyncRandom.fixedForTesting([16: try vectors.salt(), 12: try vectors.wrapNonce()])
        let row = try SyncKeyVault.wrap(vectors.dataKey(), recoveryKey: vectors.recoveryKeyValue(), userId: vectors.userId,
                                        random: random)
        #expect(row.wrappedDek == vectors.wrap.ctB64)
        #expect(row.kekSalt == vectors.kek.saltB64)
        #expect(row.wrapNonce == vectors.wrap.nonceB64)
        #expect(row.version == 1)
    }

    @Test func decryptingTheVectorRecordGivesTheExactPlaintext() throws {
        let vectors = try SyncTestVectors.load()
        let cipher = SyncRecordCipher(userId: vectors.userId, dataKey: try vectors.dataKey())
        let record = try cipher.open(vectors.recordRow)
        #expect(String(decoding: record.json, as: UTF8.self) == vectors.record.plaintextJson)
        #expect(record.collection == .notes)
        #expect(record.id == vectors.record.id)
        #expect(record.deleted == false)
    }

    @Test func encryptingTheVectorPlaintextReproducesTheCiphertext() throws {
        let vectors = try SyncTestVectors.load()
        let cipher = SyncRecordCipher(userId: vectors.userId, dataKey: try vectors.dataKey(),
                                      random: .fixedForTesting([12: try vectors.recordNonce()]))
        let plain = SyncPlainRecord(id: vectors.record.id, collection: .notes, json: Data(vectors.record.plaintextJson.utf8),
                                    modifiedAt: vectors.record.modifiedAt, deviceId: vectors.record.deviceId, deleted: false)
        let item = try cipher.seal(plain)
        #expect(item.ct == vectors.record.ctB64)
        #expect(item.nonce == vectors.record.nonceB64)
        #expect(item.collection == "notes")
        #expect(item.schemaVersion == 1)
    }

    @Test func rawCryptoMatchesTheVectorRecord() throws {
        let vectors = try SyncTestVectors.load()
        let sealed = try SyncCrypto.seal(Data(vectors.record.plaintextJson.utf8), key: vectors.dataKey().symmetricKey,
                                         nonce: vectors.recordNonce(), aad: Data(vectors.record.aad.utf8))
        #expect(SyncCrypto.base64(sealed) == vectors.record.ctB64)
    }

    @Test func recoveryKeyHexEncodesToTheVectorText() throws {
        let vectors = try SyncTestVectors.load()
        #expect(try vectors.recoveryKeyValue().text == vectors.recoveryKey.text)
    }

    @Test func recoveryKeyVectorTextDecodesToTheHex() throws {
        let vectors = try SyncTestVectors.load()
        let key = try RecoveryKey(text: vectors.recoveryKey.text)
        #expect(key.bytes.hex == vectors.recoveryKey.hex)
    }

    @Test func wrongRecoveryKeySaysItDoesNotMatch() throws {
        let vectors = try SyncTestVectors.load()
        var bytes = Data(hex: vectors.recoveryKey.hex)
        bytes[bytes.startIndex] ^= 0x01
        let wrongKey = try RecoveryKey(bytes: bytes)
        #expect(throws: SyncKeyError.recoveryKeyMismatch) {
            try SyncKeyVault.unwrap(vectors.vaultRow, recoveryKey: wrongKey, userId: vectors.userId)
        }
        #expect(SyncKeyError.recoveryKeyMismatch.localizedDescription == "That recovery key doesn't match.")
    }

    @Test func unwrapForAnotherUserFails() throws {
        let vectors = try SyncTestVectors.load()
        #expect(throws: SyncKeyError.recoveryKeyMismatch) {
            try SyncKeyVault.unwrap(vectors.vaultRow, recoveryKey: vectors.recoveryKeyValue(),
                                    userId: "00000000-0000-0000-0000-000000000000")
        }
    }

    @Test func tamperedWrappedKeyFails() throws {
        let vectors = try SyncTestVectors.load()
        var sealed = try SyncCrypto.decodeBase64(vectors.wrap.ctB64, field: "ct")
        sealed[sealed.startIndex + 3] ^= 0x80
        var row = vectors.vaultRow
        row.wrappedDek = SyncCrypto.base64(sealed)
        #expect(throws: SyncKeyError.recoveryKeyMismatch) {
            try SyncKeyVault.unwrap(row, recoveryKey: vectors.recoveryKeyValue(), userId: vectors.userId)
        }
    }

    @Test func malformedVaultIsReportedNotCrashed() throws {
        let vectors = try SyncTestVectors.load()
        let row = SyncKeyVaultRow(kekSalt: "not base64!", wrapNonce: vectors.wrap.nonceB64, wrappedDek: vectors.wrap.ctB64)
        #expect(throws: SyncKeyError.self) {
            try SyncKeyVault.unwrap(row, recoveryKey: vectors.recoveryKeyValue(), userId: vectors.userId)
        }
    }

    @Test func freshWrapRoundTripsWithRandomSaltAndNonce() throws {
        let dek = try SyncDataKey.generate()
        let recovery = try RecoveryKey.generate()
        let first = try SyncKeyVault.wrap(dek, recoveryKey: recovery, userId: "user-1")
        let second = try SyncKeyVault.wrap(dek, recoveryKey: recovery, userId: "user-1")
        #expect(first.kekSalt != second.kekSalt)
        #expect(first.wrapNonce != second.wrapNonce)
        #expect(try SyncKeyVault.unwrap(first, recoveryKey: recovery, userId: "user-1") == dek)
        #expect(try SyncKeyVault.unwrap(second, recoveryKey: recovery, userId: "user-1") == dek)
    }
}
