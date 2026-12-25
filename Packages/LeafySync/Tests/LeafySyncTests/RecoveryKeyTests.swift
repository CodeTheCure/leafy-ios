import Foundation
import LeafySync
import Testing

@Suite("Recovery key — Crockford base32")
struct RecoveryKeyTests {
    private let vectorText = "40GJ-48S4-4MK2-EA19-58NJ-RB9E-5WR3-2CHK-6GTK-CDSR-74X3-PF1X-7RZG"
    private let vectorHex = "202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f"

    @Test func lowercaseDecodes() throws {
        #expect(try RecoveryKey(text: vectorText.lowercased()).bytes.hex == vectorHex)
    }

    @Test func mapsIAndLToOneAndOToZero() throws {
        let withLookalikes = vectorText
            .replacingOccurrences(of: "1", with: "I")
            .replacingOccurrences(of: "0", with: "O")
        #expect(withLookalikes != vectorText)
        #expect(try RecoveryKey(text: withLookalikes).bytes.hex == vectorHex)
        let withLowercaseL = vectorText.replacingOccurrences(of: "1", with: "l")
        #expect(try RecoveryKey(text: withLowercaseL).bytes.hex == vectorHex)
    }

    @Test func ignoresSpacesAndMissingDashes() throws {
        let noDashes = vectorText.replacingOccurrences(of: "-", with: "")
        #expect(try RecoveryKey(text: noDashes).bytes.hex == vectorHex)
        let spaced = vectorText.replacingOccurrences(of: "-", with: " ")
        #expect(try RecoveryKey(text: "  " + spaced + "\n").bytes.hex == vectorHex)
        let mixed = noDashes.prefix(10) + " - " + noDashes.dropFirst(10)
        #expect(try RecoveryKey(text: String(mixed)).bytes.hex == vectorHex)
    }

    @Test func rejectsCharactersOutsideTheAlphabet() {
        let withU = "U" + vectorText.dropFirst()
        #expect(throws: RecoveryKeyError.invalidCharacter("U")) { try RecoveryKey(text: withU) }
        #expect(throws: RecoveryKeyError.invalidCharacter("*")) { try RecoveryKey(text: vectorText + "*") }
        let message = RecoveryKeyError.invalidCharacter("U").localizedDescription
        #expect(message.contains("“U”"))
    }

    @Test func rejectsTheWrongLengthWithTheCount() {
        #expect(throws: RecoveryKeyError.wrongLength(51)) { try RecoveryKey(text: String(vectorText.dropLast())) }
        #expect(throws: RecoveryKeyError.wrongLength(53)) { try RecoveryKey(text: vectorText + "0") }
        #expect(RecoveryKeyError.wrongLength(51).localizedDescription == "A recovery key has 52 letters and numbers. This one has 51.")
    }

    @Test func rejectsEmptyInput() {
        #expect(throws: RecoveryKeyError.empty) { try RecoveryKey(text: " - - ") }
    }

    @Test func generatedKeysRoundTrip() throws {
        for _ in 0..<50 {
            let key = try RecoveryKey.generate()
            #expect(key.compactText.count == 52)
            #expect(key.groups.count == 13)
            #expect(key.text.count == 52 + 12)
            #expect(try RecoveryKey(text: key.text) == key)
        }
    }

    @Test func allZeroAndAllOneBytesEncodePredictably() throws {
        let zeros = try RecoveryKey(bytes: Data(repeating: 0, count: 32))
        #expect(zeros.compactText == String(repeating: "0", count: 52))
        let ones = try RecoveryKey(bytes: Data(repeating: 0xff, count: 32))
        // 256 bits = 51 full symbols plus one bit, zero-padded: "1" + "0000" = 16 = "G".
        #expect(ones.compactText == String(repeating: "Z", count: 51) + "G")
        #expect(try RecoveryKey(text: ones.text) == ones)
    }

    @Test func textOnlyUsesTheCrockfordAlphabet() throws {
        let key = try RecoveryKey.generate()
        let allowed = Set("0123456789ABCDEFGHJKMNPQRSTVWXYZ-")
        #expect(key.text.allSatisfy { allowed.contains($0) })
    }

    @Test func formatForEntryGroupsMapsAndCaps() throws {
        #expect(RecoveryKey.formatForEntry("40gj48s4") == "40GJ-48S4")
        #expect(RecoveryKey.formatForEntry("4ogj 48s") == "40GJ-48S")
        #expect(RecoveryKey.formatForEntry("u*40") == "40")
        let tooLong = String(repeating: "A", count: 60)
        #expect(RecoveryKey.formatForEntry(tooLong).replacingOccurrences(of: "-", with: "").count == 52)
        #expect(RecoveryKey.enteredCharacterCount("40GJ-48S4 ") == 8)
        let pasted = RecoveryKey.formatForEntry(vectorText.lowercased())
        #expect(pasted == vectorText)
    }

    @Test func wrongByteCountIsRejected() {
        #expect(throws: SyncCryptoError.invalidKeyLength(31)) { try RecoveryKey(bytes: Data(repeating: 1, count: 31)) }
    }
}
