import Foundation

/// Text normalisation for search and matching, ported from Rivertide `knowledge/text.ts`:
/// unicode-aware word split, lowercase, stopwords, light stemming (plural / -ing / -ed), numbers kept.
/// Stopword-only input yields no tokens.
public enum TextTokens {
    public static let minTokenLength = 2

    public static let stopwords: Set<String> = [
        "a", "about", "above", "after", "again", "against", "all", "also", "am", "an", "and", "any", "are", "as",
        "at", "be", "because", "been", "before", "being", "below", "between", "both", "but", "by", "can", "could",
        "did", "do", "does", "doing", "down", "during", "each", "even", "few", "for", "from", "further", "get",
        "got", "had", "has", "have", "having", "he", "her", "here", "hers", "herself", "him", "himself", "his",
        "how", "i", "if", "in", "into", "is", "it", "its", "itself", "just", "let", "like", "me", "more", "most",
        "much", "my", "myself", "no", "nor", "not", "now", "of", "off", "oh", "ok", "okay", "on", "once", "only",
        "or", "other", "our", "ours", "ourselves", "out", "over", "own", "really", "same", "she", "should", "so",
        "some", "such", "than", "that", "the", "their", "theirs", "them", "themselves", "then", "there", "these",
        "they", "this", "those", "through", "to", "too", "under", "until", "up", "us", "very", "was", "we", "well",
        "were", "what", "when", "where", "which", "while", "who", "whom", "why", "will", "with", "would", "yeah",
        "yes", "you", "your", "yours", "yourself", "yourselves", "um", "uh", "er", "ah", "hmm", "mm",
        "i'm", "i've", "i'd", "i'll", "it's", "don't", "doesn't", "didn't", "can't", "won't", "isn't", "aren't",
        "wasn't", "weren't", "you're", "you've", "we're", "they're", "that's", "there's", "what's", "let's",
    ]

    static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
        default: return false
        }
    }

    static func isNumber(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .decimalNumber, .letterNumber, .otherNumber: return true
        default: return false
        }
    }

    static func isApostrophe(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "'" || scalar == "\u{2019}"
    }

    public static func isNumeric(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy(isNumber)
    }

    /// Matches `/[\p{L}\p{N}]+(?:['’][\p{L}]+)*/gu` over the lowercased text; apostrophes become `'`.
    public static func words(_ text: String) -> [String] {
        let scalars = Array(text.lowercased().unicodeScalars)
        var result: [String] = []
        var index = 0
        while index < scalars.count {
            guard isLetter(scalars[index]) || isNumber(scalars[index]) else {
                index += 1
                continue
            }
            var word = String.UnicodeScalarView()
            while index < scalars.count, isLetter(scalars[index]) || isNumber(scalars[index]) {
                word.append(scalars[index])
                index += 1
            }
            // Apostrophe groups: only letters may follow.
            while index + 1 < scalars.count, isApostrophe(scalars[index]), isLetter(scalars[index + 1]) {
                word.append("'")
                index += 1
                while index < scalars.count, isLetter(scalars[index]) {
                    word.append(scalars[index])
                    index += 1
                }
            }
            result.append(String(word))
        }
        return result
    }

    /// Light suffix stripping, applied identically to documents and queries.
    public static func stem(_ word: String) -> String {
        if isNumeric(word) || word.count <= 3 { return word }
        if word.hasSuffix("ies"), word.count > 4 { return String(word.dropLast(3)) + "y" }
        if word.hasSuffix("sses") { return String(word.dropLast(2)) }
        if word.hasSuffix("ing"), word.count > 5 { return undouble(String(word.dropLast(3))) }
        if word.hasSuffix("ed"), word.count > 4, !word.hasSuffix("eed") { return undouble(String(word.dropLast(2))) }
        if word.hasSuffix("s"), !(word.hasSuffix("ss") || word.hasSuffix("us") || word.hasSuffix("is")) {
            return String(word.dropLast())
        }
        return word
    }

    private static func undouble(_ base: String) -> String {
        guard base.count > 3, let last = base.last else { return base }
        let secondLast = base[base.index(base.endIndex, offsetBy: -2)]
        let doubled = last == secondLast && !"lsz".contains(last)
        return doubled ? String(base.dropLast()) : base
    }

    /// Search tokens: words minus stopwords and 1-letter noise, possessives dropped, stemmed.
    public static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        for word in words(text) where !stopwords.contains(word) {
            let bare = word.hasSuffix("'s") ? String(word.dropLast(2)) : word
            if bare.count < minTokenLength && !isNumeric(bare) { continue }
            tokens.append(stem(bare))
        }
        return tokens
    }

    /// Tokens that carry meaning on their own (fact dedupe): ≥ 4 chars or numbers.
    public static func significantTerms(_ text: String) -> Set<String> {
        Set(tokenize(text).filter { $0.count >= 4 || isNumeric($0) })
    }

    public static func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        if a.isEmpty && b.isEmpty { return 0 }
        let shared = a.intersection(b).count
        return Double(shared) / Double(a.count + b.count - shared)
    }

    /// Label similarity for fact dedupe: token Jaccard over normalised labels.
    public static func labelSimilarity(_ a: String, _ b: String) -> Double {
        let left = Set(tokenize(a))
        let right = Set(tokenize(b))
        if left.isEmpty || right.isEmpty {
            return a.trimmingCharacters(in: .whitespaces).lowercased() == b.trimmingCharacters(in: .whitespaces).lowercased() ? 1 : 0
        }
        return jaccard(left, right)
    }
}
