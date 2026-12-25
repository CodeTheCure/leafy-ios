import Foundation

/// A tiny `NSRegularExpression` wrapper with JavaScript-like helpers, so the grammar ports from
/// Rivertide (`router.ts`, `time-grammar.ts`) read almost line for line. Internal to the kit.
struct RX: @unchecked Sendable {
    let regex: NSRegularExpression

    init(_ pattern: String, caseInsensitive: Bool = false) {
        do {
            regex = try NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
        } catch {
            preconditionFailure("Invalid pattern \(pattern): \(error)")
        }
    }

    private static func range(of text: String) -> NSRange {
        NSRange(location: 0, length: (text as NSString).length)
    }

    /// Groups of the first match (index 0 is the whole match); nil for groups that did not take part.
    func match(_ text: String) -> [String?]? {
        let ns = text as NSString
        guard let result = regex.firstMatch(in: text, range: Self.range(of: text)) else { return nil }
        return (0..<result.numberOfRanges).map { index in
            let range = result.range(at: index)
            return range.location == NSNotFound ? nil : ns.substring(with: range)
        }
    }

    func test(_ text: String) -> Bool {
        regex.firstMatch(in: text, range: Self.range(of: text)) != nil
    }

    /// Replaces every match using a `$1`-style template.
    func replacingAll(in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: Self.range(of: text), withTemplate: template)
    }

    /// Replaces the first match only (JavaScript `replace` with a non-global pattern).
    func replacingFirst(in text: String, with replacement: String) -> String {
        let ns = text as NSString
        guard let result = regex.firstMatch(in: text, range: Self.range(of: text)) else { return text }
        return ns.replacingCharacters(in: result.range, with: replacement)
    }

    /// Replaces every match with the closure's output (called in order, left to right).
    func replacingAll(in text: String, using transform: ([String?]) -> String) -> String {
        let ns = text as NSString
        var output = ""
        var cursor = 0
        for result in regex.matches(in: text, range: Self.range(of: text)) {
            output += ns.substring(with: NSRange(location: cursor, length: result.range.location - cursor))
            let groups: [String?] = (0..<result.numberOfRanges).map { index in
                let range = result.range(at: index)
                return range.location == NSNotFound ? nil : ns.substring(with: range)
            }
            output += transform(groups)
            cursor = result.range.location + result.range.length
        }
        output += ns.substring(from: cursor)
        return output
    }
}

extension String {
    /// Trims and collapses runs of whitespace to one space.
    var collapsedSpaces: String {
        split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// First letter upper-cased, the rest untouched ("dr. Rao" → "Dr. Rao").
    var sentenceCased: String {
        guard let first = first else { return self }
        return first.uppercased() + dropFirst()
    }
}
