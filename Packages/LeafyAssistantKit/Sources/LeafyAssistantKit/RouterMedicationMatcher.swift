import Foundation

/// Matches a spoken medication name ("ondansetron", "my zofran", "ondansetrone") to the person's
/// list. Ambiguous matches return nil so the agent (or the person) can clarify.
public enum RouterMedicationMatcher {
    /// Lowercase letters and digits only, words separated by single spaces.
    public static func normalize(_ text: String) -> String {
        let mapped = text.lowercased().unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        return String(mapped).collapsedSpaces
    }

    public static func match(_ spoken: String, in medications: [RouterMedication]) -> RouterMedication? {
        var query = normalize(spoken)
        for prefix in ["my ", "the ", "a "] where query.hasPrefix(prefix) {
            query = String(query.dropFirst(prefix.count))
        }
        guard query.count >= 2, !medications.isEmpty else { return nil }
        let entries = medications.map { (medication: $0, name: normalize($0.name)) }

        let tiers: [(String) -> Bool] = [
            { $0 == query },
            { $0.split(separator: " ").first.map(String.init) == query },
            { query.count >= 3 && " \($0) ".contains(" \(query) ") },
            { $0.count >= 3 && " \(query) ".contains(" \($0) ") },
            { name in
                let first = name.split(separator: " ").first.map(String.init) ?? name
                return query.count >= 6 && first.count >= 6 && editDistance(first, query) <= (first.count >= 9 ? 2 : 1)
            },
        ]
        for tier in tiers {
            let found = entries.filter { tier($0.name) }
            let unique = Dictionary(grouping: found, by: { $0.medication.id })
            if unique.count == 1 { return found[0].medication }
            if unique.count > 1 { return nil }
        }
        return nil
    }

    /// Levenshtein distance (small strings only).
    static func editDistance(_ lhs: String, _ rhs: String) -> Int {
        let a = Array(lhs)
        let b = Array(rhs)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }
}
