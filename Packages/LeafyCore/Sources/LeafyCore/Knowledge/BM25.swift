import Foundation

/// Okapi BM25 (k1 = 1.2, b = 0.75) over pre-tokenised documents, ported from Rivertide
/// `knowledge/bm25.ts`. Pure functions; callers keep documents and recompute stats when the corpus changes.
public enum BM25 {
    public static let k1 = 1.2
    public static let b = 0.75

    public struct Doc<Meta> {
        public let meta: Meta
        public let length: Int
        public let tf: [String: Int]

        public init(meta: Meta, tokens: [String]) {
            self.meta = meta
            self.length = tokens.count
            var counts: [String: Int] = [:]
            for token in tokens { counts[token, default: 0] += 1 }
            self.tf = counts
        }
    }

    public struct CorpusStats: Sendable {
        public let n: Int
        public let avgLength: Double
        public let df: [String: Int]
    }

    public struct Ranked<Meta> {
        public let doc: Doc<Meta>
        public let score: Double
    }

    /// Document frequency and average length.
    public static func stats<Meta>(_ docs: [Doc<Meta>]) -> CorpusStats {
        var df: [String: Int] = [:]
        var total = 0
        for doc in docs {
            total += doc.length
            for term in doc.tf.keys { df[term, default: 0] += 1 }
        }
        return CorpusStats(n: docs.count, avgLength: docs.isEmpty ? 0 : Double(total) / Double(docs.count), df: df)
    }

    public static func idf(_ stats: CorpusStats, _ term: String) -> Double {
        let df = Double(stats.df[term] ?? 0)
        return log(1 + (Double(stats.n) - df + 0.5) / (df + 0.5))
    }

    public static func score<Meta>(_ doc: Doc<Meta>, queryTerms: [String], stats: CorpusStats) -> Double {
        guard doc.length > 0, stats.avgLength > 0 else { return 0 }
        let norm = k1 * (1 - b + b * Double(doc.length) / stats.avgLength)
        var score = 0.0
        for term in Set(queryTerms) {
            let tf = Double(doc.tf[term] ?? 0)
            guard tf > 0 else { continue }
            score += idf(stats, term) * ((tf * (k1 + 1)) / (tf + norm))
        }
        return score
    }

    /// Documents with a positive score, best first (ties keep corpus order).
    public static func rank<Meta>(_ docs: [Doc<Meta>], queryTerms: [String], stats: CorpusStats) -> [Ranked<Meta>] {
        guard !queryTerms.isEmpty else { return [] }
        let scored = docs.enumerated().compactMap { index, doc -> (Int, Ranked<Meta>)? in
            let value = score(doc, queryTerms: queryTerms, stats: stats)
            return value > 0 ? (index, Ranked(doc: doc, score: value)) : nil
        }
        return scored.sorted { lhs, rhs in
            lhs.1.score == rhs.1.score ? lhs.0 < rhs.0 : lhs.1.score > rhs.1.score
        }.map(\.1)
    }
}

extension BM25.Doc: Sendable where Meta: Sendable {}
extension BM25.Ranked: Sendable where Meta: Sendable {}
