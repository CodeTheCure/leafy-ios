import Foundation

/// Why a typed or scanned recovery key couldn't be read. Messages are plain and say what to do.
public enum RecoveryKeyError: Error, Equatable, Sendable, LocalizedError {
    case empty
    case invalidCharacter(Character)
    case wrongLength(Int)

    public var errorDescription: String? {
        switch self {
        case .empty:
            return "Enter your recovery key."
        case .invalidCharacter(let character):
            return "“\(character)” isn't used in recovery keys. Check that character and try again."
        case .wrongLength(let count):
            return "A recovery key has \(RecoveryKey.characterCount) letters and numbers. This one has \(count)."
        }
    }
}

/// 32 random bytes shown once as Crockford base32 (alphabet `0123456789ABCDEFGHJKMNPQRSTVWXYZ`,
/// no padding, 52 characters, grouped by 4 with `-`). Decoding is case-insensitive, ignores `-`
/// and spaces, and maps `I`/`L` → `1` and `O` → `0` (docs/SYNC.md §2).
public struct RecoveryKey: Sendable, Equatable {
    public static let byteCount = 32
    public static let characterCount = 52
    public static let groupSize = 4
    public static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    public let bytes: Data

    public init(bytes: Data) throws {
        guard bytes.count == Self.byteCount else { throw SyncCryptoError.invalidKeyLength(bytes.count) }
        self.bytes = bytes
    }

    /// Parses typed or scanned text.
    public init(text: String) throws {
        let symbols = try Self.symbols(from: text)
        guard !symbols.isEmpty else { throw RecoveryKeyError.empty }
        guard symbols.count == Self.characterCount else { throw RecoveryKeyError.wrongLength(symbols.count) }
        self.bytes = Self.unpack(symbols)
    }

    public static func generate(random: SyncRandom = .system) throws -> RecoveryKey {
        try RecoveryKey(bytes: random.bytes(byteCount))
    }

    /// `XXXX-XXXX-…` (13 groups of 4).
    public var text: String { Self.group(compactText) }

    /// The 52 characters without dashes.
    public var compactText: String {
        String(Self.pack(bytes).map { Self.alphabet[Int($0)] })
    }

    /// The groups, for display one per cell.
    public var groups: [String] {
        Self.chunks(Array(compactText), size: Self.groupSize).map { String($0) }
    }

    // MARK: - Typing help

    /// Normalises what someone is typing: uppercases, maps I/L → 1 and O → 0, drops anything that
    /// can't be in a key, caps at 52 characters and regroups by 4 with dashes.
    public static func formatForEntry(_ input: String) -> String {
        let cleaned = input.uppercased().compactMap { character -> Character? in
            guard let mapped = canonical(character) else { return nil }
            return alphabet.contains(mapped) ? mapped : nil
        }
        return group(String(cleaned.prefix(characterCount)))
    }

    /// How many key characters `input` holds (ignoring dashes, spaces and anything invalid).
    public static func enteredCharacterCount(_ input: String) -> Int {
        input.uppercased().reduce(0) { count, character in
            guard let mapped = canonical(character), alphabet.contains(mapped) else { return count }
            return count + 1
        }
    }

    // MARK: - Internals

    private static func canonical(_ character: Character) -> Character? {
        switch character {
        case "-", " ", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\t", "\n", "\r", "\u{00A0}":
            return nil
        case "I", "L": return "1"
        case "O": return "0"
        default: return character
        }
    }

    private static func symbols(from text: String) throws -> [UInt8] {
        var values: [UInt8] = []
        values.reserveCapacity(characterCount)
        for character in text.uppercased() {
            guard let mapped = canonical(character) else { continue }
            guard let index = alphabet.firstIndex(of: mapped) else {
                throw RecoveryKeyError.invalidCharacter(character)
            }
            values.append(UInt8(index))
        }
        return values
    }

    /// Big-endian 5-bit groups; the final group is zero-padded (256 bits → 52 symbols).
    private static func pack(_ data: Data) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(characterCount)
        var buffer: UInt32 = 0
        var bits = 0
        for byte in data {
            buffer = (buffer << 8) | UInt32(byte)
            bits += 8
            while bits >= 5 {
                output.append(UInt8((buffer >> UInt32(bits - 5)) & 0x1f))
                bits -= 5
            }
        }
        if bits > 0 {
            output.append(UInt8((buffer << UInt32(5 - bits)) & 0x1f))
        }
        return output
    }

    /// Inverse of `pack`; trailing padding bits are ignored.
    private static func unpack(_ symbols: [UInt8]) -> Data {
        var output = Data()
        output.reserveCapacity(byteCount)
        var buffer: UInt32 = 0
        var bits = 0
        for symbol in symbols {
            buffer = (buffer << 5) | UInt32(symbol)
            bits += 5
            if bits >= 8 {
                output.append(UInt8((buffer >> UInt32(bits - 8)) & 0xff))
                bits -= 8
            }
            if output.count == byteCount { break }
        }
        return output
    }

    private static func group(_ compact: String) -> String {
        chunks(Array(compact), size: groupSize).map { String($0) }.joined(separator: "-")
    }

    private static func chunks<T>(_ items: [T], size: Int) -> [ArraySlice<T>] {
        stride(from: 0, to: items.count, by: size).map { items[$0..<min($0 + size, items.count)] }
    }
}
