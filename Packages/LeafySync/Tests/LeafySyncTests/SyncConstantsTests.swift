import LeafySync
import Testing

@Suite("Sync constants")
struct SyncConstantsTests {
    @Test func wireConstantsMatchTheSpec() {
        #expect(LeafySync.kekInfo == "rivertide/kek/v1")
        #expect(LeafySync.dekAADPrefix == "rivertide/dek/v1")
        #expect(LeafySync.recordAADPrefix == "rivertide/rec/v2")
        #expect(LeafySync.pushBatchSize == 200)
        #expect(LeafySync.pullPageSize == 500)
        #expect(LeafySync.maxPlaintextBytes == 1_500_000)
        #expect(SyncCrypto.nonceLength == 12)
        #expect(SyncCrypto.saltLength == 16)
        #expect(SyncCrypto.tagLength == 16)
    }
}
