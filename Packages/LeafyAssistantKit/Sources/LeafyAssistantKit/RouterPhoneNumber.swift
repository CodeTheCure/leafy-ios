import Foundation

/// Finds the phone number at the start of "555 0100 I'm running late", which speech and typing both
/// split into several words. The message can start with a number too ("555 0100 10 minutes late").
enum RouterPhoneNumber {
    private static let characters = CharacterSet(charactersIn: "+0123456789-().")
    /// Where the words of a US or Canadian number may end, by how many digits the number has.
    private static let northAmericanBreaks: [Int: Set<Int>] = [7: [3, 7], 10: [3, 6, 10], 11: [1, 4, 7, 11]]
    private static let otherLengths = 8...15
    private static let lengthsAfterZero = 10...11
    private static let shortCodeLengths = 5...6
    private static let helpLines: Set<String> = ["911", "988", "112", "999"]

    /// How many of the leading words make up a phone number: 0 if there isn't one, nil if there is one but
    /// its end isn't clear ("9123 4567 10 minutes"), so nobody gets a guess.
    static func wordCount(in words: [String]) -> Int? {
        let run = Array(words.prefix(while: isPart))
        guard let first = run.first else { return 0 }
        let ends = run.indices.map { index in run[...index].reduce(0) { $0 + digits($1).count } }
        if let count = northAmericanCount(ends: ends, digits: digits(run.joined())) { return count }
        if helpLines.contains(first) { return 1 }
        let isNational = first.hasPrefix("0")
        let lengths = isNational ? lengthsAfterZero : otherLengths
        var counts = ends.indices.filter { lengths.contains(ends[$0]) }.map { $0 + 1 }
        if !isNational, !first.hasPrefix("+"), shortCodeLengths.contains(ends[0]) { counts.append(1) }
        return counts.count == 1 ? counts[0] : nil
    }

    private static func northAmericanCount(ends: [Int], digits: String) -> Int? {
        ends.indices.first { index in
            guard let breaks = northAmericanBreaks[ends[index]], breaks.isSuperset(of: ends[...index]) else { return false }
            return ends[index] == 11 ? digits.hasPrefix("1") : !digits.hasPrefix("0") && !digits.hasPrefix("1")
        }.map { $0 + 1 }
    }

    private static func isPart(_ word: String) -> Bool {
        word.unicodeScalars.allSatisfy(characters.contains) && word.contains(where: \.isNumber)
    }

    private static func digits(_ text: String) -> String { text.filter(\.isNumber) }
}
