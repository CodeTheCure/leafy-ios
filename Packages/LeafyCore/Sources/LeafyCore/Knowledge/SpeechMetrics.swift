import Foundation

/// Deterministic speech metrics from the person's own words, ported from Rivertide
/// `analytics/metrics.ts`. Not a diagnosis — these are personal, relative signals.
public enum SpeechMetrics {
    public static let minSessionWords = 5
    public static let minTimingMs = 1000
    public static let maxPlausibleWpm = 400.0
    public static let mattrWindow = 25

    public struct Session: Hashable, Sendable, Codable {
        public var createdAt: Date
        public var durationMs: Int
        public var speechMs: Int
        public var words: Int
        public var wpm: Double
        public var fillerCount: Int
        public var fillerRate: Double
        public var repetitionCount: Int
        public var selfCorrectionCount: Int
        public var typeTokenRatio: Double
        public var hourOfDay: Int
    }

    private static func regex(_ pattern: String, caseInsensitive: Bool) -> NSRegularExpression {
        // Patterns are constants; a failure here is a programming error caught by tests.
        try! NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    }

    private static let fillerPatterns: [NSRegularExpression] = [
        regex(#"\b(?:u+m+|u+h+m*|a+h+)\b"#, caseInsensitive: true),
        // Case-sensitive so the acronym "ER" (emergency room) is never counted as a filler.
        regex(#"\b[Ee]r+m*\b"#, caseInsensitive: false),
        regex(#"(?:,\s*like\b,?|\blike\s*,)"#, caseInsensitive: true),
        regex(#"\b(?:you\s+know|i\s+mean|sort\s+of|kind\s+of)\b"#, caseInsensitive: true),
    ]

    private static let selfCorrection = regex(#"\b(?:no,?\s+wait|i\s+mean|actually|sorry|scratch\s+that|let\s+me\s+rephrase)\b"#,
                                              caseInsensitive: true)

    private static func count(_ text: String, _ pattern: NSRegularExpression) -> Int {
        pattern.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    public static func countFillers(_ text: String) -> Int {
        fillerPatterns.reduce(0) { $0 + count(text, $1) }
    }

    public static func countSelfCorrections(_ text: String) -> Int {
        count(text, selfCorrection)
    }

    /// Immediate repeats: a repeated word ("I I think") or a repeated pair ("I went I went").
    public static func countRepetitions(_ tokens: [String]) -> Int {
        var total = 0
        var index = 1
        while index < tokens.count {
            let pairRepeats = index + 2 < tokens.count && tokens[index - 1] != tokens[index]
                && tokens[index - 1] == tokens[index + 1] && tokens[index] == tokens[index + 2]
            if pairRepeats {
                total += 1
                index += 3
            } else {
                if tokens[index] == tokens[index - 1] { total += 1 }
                index += 1
            }
        }
        return total
    }

    /// Moving-average type-token ratio (window 25); plain TTR for shorter texts.
    public static func movingTypeTokenRatio(_ tokens: [String], window: Int = mattrWindow) -> Double {
        guard !tokens.isEmpty else { return 0 }
        if tokens.count <= window { return Double(Set(tokens).count) / Double(tokens.count) }
        var counts: [String: Int] = [:]
        for token in tokens.prefix(window) { counts[token, default: 0] += 1 }
        var total = Double(counts.count) / Double(window)
        for index in window..<tokens.count {
            let out = tokens[index - window]
            let remaining = (counts[out] ?? 0) - 1
            if remaining <= 0 { counts.removeValue(forKey: out) } else { counts[out] = remaining }
            counts[tokens[index], default: 0] += 1
            total += Double(counts.count) / Double(window)
        }
        return total / Double(tokens.count - window + 1)
    }

    /// Word-level Levenshtein distance.
    public static func editDistance(_ a: [String], _ b: [String]) -> Int {
        var previous = Array(0...b.count)
        for i in stride(from: 1, through: a.count, by: 1) {
            var current = [i]
            for j in stride(from: 1, through: b.count, by: 1) {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current.append(min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost))
            }
            previous = current
        }
        return previous[b.count]
    }

    public static func wordsPerMinute(words: Int, speechMs: Int, durationMs: Int) -> Double {
        let timing = speechMs >= minTimingMs ? speechMs : durationMs >= minTimingMs ? durationMs : 0
        guard timing > 0 else { return 0 }
        let wpm = Double(words) / (Double(timing) / 60_000)
        return wpm > maxPlausibleWpm ? 0 : wpm
    }

    private static func round(_ value: Double, _ digits: Int) -> Double {
        let factor = pow(10, Double(digits))
        return (value * factor).rounded() / factor
    }

    /// Metrics for one spoken request, or nil when it is too short to say anything.
    public static func session(raw: String, createdAt: Date, durationMs: Int, speechMs: Int,
                               calendar: Calendar = .current) -> Session? {
        let tokens = TextTokens.words(raw)
        guard tokens.count >= minSessionWords else { return nil }
        let fillers = countFillers(raw)
        return Session(
            createdAt: createdAt,
            durationMs: durationMs,
            speechMs: speechMs,
            words: tokens.count,
            wpm: round(wordsPerMinute(words: tokens.count, speechMs: speechMs, durationMs: durationMs), 1),
            fillerCount: fillers,
            fillerRate: round(100 * Double(fillers) / Double(tokens.count), 2),
            repetitionCount: countRepetitions(tokens),
            selfCorrectionCount: countSelfCorrections(raw),
            typeTokenRatio: round(movingTypeTokenRatio(tokens), 3),
            hourOfDay: calendar.component(.hour, from: createdAt))
    }

    // History from the phone stores spoken time only; 0 means typed (or not measured).
    /// A gentle, plain-language observation comparing the last 7 days with the 21 days before,
    /// or nil when there isn't enough to say. Never a diagnosis.
    public static func gentleInsight(history: [HistoryItem], now: Date = Date(), calendar: Calendar = .current) -> String? {
        let sessions = history.filter { $0.durationMs > 0 }.compactMap { item in
            session(raw: item.raw, createdAt: item.createdAt, durationMs: item.durationMs, speechMs: 0, calendar: calendar)
        }
        let weekAgo = now.addingTimeInterval(-7 * 86_400)
        let monthAgo = now.addingTimeInterval(-28 * 86_400)
        let recent = sessions.filter { $0.createdAt >= weekAgo }
        let baseline = sessions.filter { $0.createdAt < weekAgo && $0.createdAt >= monthAgo }
        guard recent.count >= 3, baseline.count >= 5 else { return nil }
        let recentRate = recent.map(\.fillerRate).reduce(0, +) / Double(recent.count)
        let baseRate = baseline.map(\.fillerRate).reduce(0, +) / Double(baseline.count)
        let recentWpm = recent.map(\.wpm).filter { $0 > 0 }
        let baseWpm = baseline.map(\.wpm).filter { $0 > 0 }
        if !recentWpm.isEmpty, !baseWpm.isEmpty {
            let r = recentWpm.reduce(0, +) / Double(recentWpm.count)
            let b = baseWpm.reduce(0, +) / Double(baseWpm.count)
            if r < b * 0.85 { return "You've been speaking a little more slowly this week. That's okay — go at your own pace." }
            if r > b * 1.1 { return "Your speech has been flowing a bit more easily this week." }
        }
        if recentRate > baseRate + 2 { return "Words have taken a little more searching this week. Rest helps, and so do short notes." }
        if recentRate + 2 < baseRate { return "You've been finding words a little more easily this week." }
        return "Your speech this week looks about the same as usual."
    }
}

/// Adds up the time someone is actually talking, from the moments new words arrive. Pauses to think,
/// and the silence that ends listening, count for no more than a short gap.
public struct SpokenTimeMeter: Sendable {
    public static let maxGap: TimeInterval = 0.7
    /// Time credited to the first words heard.
    public static let firstWords: TimeInterval = 0.4

    private var last: Date?
    private var total: TimeInterval = 0

    public init() {}

    public var milliseconds: Int { Int((total * 1000).rounded()) }

    public mutating func heard(at date: Date) {
        if let last {
            total += min(max(date.timeIntervalSince(last), 0), Self.maxGap)
        } else {
            total += Self.firstWords
        }
        last = date
    }
}
