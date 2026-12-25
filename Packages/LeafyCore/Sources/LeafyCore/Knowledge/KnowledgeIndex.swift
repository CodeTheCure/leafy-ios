import Foundation

/// Splits text into overlapping chunks (≈700 chars, 100 overlap) on paragraph → sentence → word
/// boundaries, like Rivertide `knowledge/passages.ts`.
public enum Passages {
    public static let chunkSize = 700
    public static let chunkOverlap = 100

    public static func chunk(_ text: String, size: Int = chunkSize, overlap: Int = chunkOverlap) -> [String] {
        var chunks: [String] = []
        var current = ""
        for unit in units(text, size: size) {
            if current.isEmpty {
                current = unit.text
                continue
            }
            let separator = unit.newParagraph ? "\n\n" : " "
            if current.count + separator.count + unit.text.count <= size {
                current += separator + unit.text
                continue
            }
            chunks.append(current)
            let tail = overlapTail(current, overlap: overlap)
            current = tail.isEmpty ? unit.text : "\(tail) \(unit.text)"
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    private struct Unit {
        let text: String
        let newParagraph: Bool
    }

    private static func units(_ text: String, size: Int) -> [Unit] {
        var result: [Unit] = []
        let paragraphs = text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
        for paragraph in paragraphs {
            let clean = paragraph.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
                .joined(separator: " ")
            guard !clean.isEmpty else { continue }
            let sentences = clean.count <= size ? [clean] : sentencesOf(clean).flatMap { splitLong($0, size: size) }
            for (index, sentence) in sentences.enumerated() {
                result.append(Unit(text: sentence, newParagraph: index == 0))
            }
        }
        return result
    }

    private static func sentencesOf(_ text: String) -> [String] {
        var sentences: [String] = []
        var current = ""
        var previousWasEnd = false
        for character in text {
            if previousWasEnd && character.isWhitespace {
                sentences.append(current)
                current = ""
                previousWasEnd = false
                continue
            }
            current.append(character)
            previousWasEnd = ".!?…".contains(character)
        }
        if !current.isEmpty { sentences.append(current) }
        return sentences.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func splitLong(_ text: String, size: Int) -> [String] {
        var pieces: [String] = []
        var rest = Substring(text)
        while rest.count > size {
            let limit = rest.index(rest.startIndex, offsetBy: size)
            let head = rest[..<limit]
            let cut = head.lastIndex(of: " ").map { rest.distance(from: rest.startIndex, to: $0) } ?? 0
            let at = cut > size / 2 ? cut : size
            let splitIndex = rest.index(rest.startIndex, offsetBy: at)
            pieces.append(rest[..<splitIndex].trimmingCharacters(in: .whitespaces))
            rest = rest[splitIndex...].drop(while: { $0 == " " })
        }
        if !rest.isEmpty { pieces.append(String(rest)) }
        return pieces
    }

    private static func overlapTail(_ text: String, overlap: Int) -> String {
        guard overlap > 0, text.count > overlap else { return "" }
        let slice = String(text.suffix(overlap))
        if let range = slice.range(of: #"[.!?]\s+\S"#, options: .regularExpression) {
            return String(slice[slice.index(after: range.lowerBound)...]).trimmingCharacters(in: .whitespaces)
        }
        if let space = slice.firstIndex(of: " ") {
            return String(slice[slice.index(after: space)...]).trimmingCharacters(in: .whitespaces)
        }
        return ""
    }

    /// The ~`maxChars` window of `text` with the most query-term hits, with ellipses when cut.
    public static func snippet(_ text: String, queryTerms: [String], maxChars: Int = 160) -> String {
        let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        guard flat.count > maxChars else { return flat }
        let wanted = Set(queryTerms)
        let tokens = flat.split(separator: " ", omittingEmptySubsequences: true)
        var bestStart = 0
        var bestHits = -1
        for start in tokens.indices {
            var length = 0
            var hits = 0
            var index = start
            while index < tokens.count, length + tokens[index].count + 1 <= maxChars {
                let token = TextTokens.tokenize(String(tokens[index])).first ?? ""
                if wanted.contains(token) { hits += 1 }
                length += tokens[index].count + 1
                index += 1
            }
            if hits > bestHits {
                bestHits = hits
                bestStart = start
            }
            if index >= tokens.count { break }
        }
        var pieces: [Substring] = []
        var length = 0
        var index = bestStart
        while index < tokens.count, length + tokens[index].count + 1 <= maxChars {
            pieces.append(tokens[index])
            length += tokens[index].count + 1
            index += 1
        }
        let body = pieces.joined(separator: " ")
        return (bestStart > 0 ? "…" : "") + body + (index < tokens.count ? "…" : "")
    }
}

/// Something the person saved that chat and `search_notes` can cite.
public struct KnowledgeSource: Hashable, Sendable, Identifiable {
    public var kind: CitationKind
    public var id: String
    public var title: String
    public var text: String
    public var date: Date?

    public init(kind: CitationKind, id: String, title: String, text: String, date: Date? = nil) {
        self.kind = kind
        self.id = id
        self.title = title
        self.text = text
        self.date = date
    }
}

public struct KnowledgeHit: Hashable, Sendable, Identifiable {
    public var source: KnowledgeSource
    /// The matching chunk (≤ ~700 chars).
    public var passage: String
    public var snippet: String
    public var score: Double
    public var id: String { "\(source.kind.rawValue):\(source.id):\(passage.hashValue)" }

    public var citation: Citation {
        Citation(kind: source.kind, id: source.id, title: source.title, snippet: snippet)
    }
}

/// On-device retrieval over notes, facts, documents and the health journal (BM25 like the Mac).
public struct KnowledgeIndex: Sendable {
    private struct Meta: Sendable {
        let sourceIndex: Int
        let passage: String
    }

    private let sources: [KnowledgeSource]
    private let docs: [BM25.Doc<Meta>]
    private let stats: BM25.CorpusStats

    public init(sources: [KnowledgeSource]) {
        self.sources = sources
        var docs: [BM25.Doc<Meta>] = []
        for (index, source) in sources.enumerated() {
            let titled = source.title.isEmpty ? source.text : "\(source.title)\n\n\(source.text)"
            for chunk in Passages.chunk(titled) {
                docs.append(BM25.Doc(meta: Meta(sourceIndex: index, passage: chunk), tokens: TextTokens.tokenize(chunk)))
            }
        }
        self.docs = docs
        self.stats = BM25.stats(docs)
    }

    public var isEmpty: Bool { docs.isEmpty }
    public var sourceCount: Int { sources.count }

    /// Best passages first, at most `perSource` passages from any one source.
    public func search(_ query: String, limit: Int = 6, perSource: Int = 2) -> [KnowledgeHit] {
        let terms = TextTokens.tokenize(query)
        guard !terms.isEmpty else { return [] }
        var perSourceCount: [Int: Int] = [:]
        var hits: [KnowledgeHit] = []
        for ranked in BM25.rank(docs, queryTerms: terms, stats: stats) {
            let meta = ranked.doc.meta
            guard perSourceCount[meta.sourceIndex, default: 0] < perSource else { continue }
            perSourceCount[meta.sourceIndex, default: 0] += 1
            hits.append(KnowledgeHit(source: sources[meta.sourceIndex], passage: meta.passage,
                                     snippet: Passages.snippet(meta.passage, queryTerms: terms), score: ranked.score))
            if hits.count >= limit { break }
        }
        return hits
    }
}

/// Turns saved records into searchable sources. Journal entries become short readable sentences.
public enum KnowledgeSources {
    public static func build(notes: [Note] = [], facts: [Fact] = [], documents: [LeafyDocument] = [],
                             symptoms: [SymptomLog] = [], medications: [Medication] = [],
                             appointments: [Appointment] = [], history: [HistoryItem] = [],
                             now: Date = Date(), calendar: Calendar = .current) -> [KnowledgeSource] {
        var sources: [KnowledgeSource] = []
        sources += notes.map { KnowledgeSource(kind: .note, id: $0.id, title: $0.title, text: $0.body, date: $0.updatedAt) }
        sources += facts.map {
            KnowledgeSource(kind: .fact, id: $0.id, title: $0.label,
                            text: "\($0.category.label): \($0.label). \($0.value)", date: $0.updatedAt)
        }
        sources += documents.map { KnowledgeSource(kind: .document, id: $0.id, title: $0.name, text: $0.text, date: $0.createdAt) }
        sources += symptoms.map { log in
            let notes = log.notes.isEmpty ? "" : " Notes: \(log.notes)"
            return KnowledgeSource(kind: .journal, id: log.id, title: "Symptom: \(log.symptom)",
                                   text: "\(log.symptom), severity \(log.severity) out of 10 (\(Severity.word(for: log.severity).lowercased())), logged \(spoken(log.occurredAt, calendar: calendar)).\(notes)",
                                   date: log.occurredAt)
        }
        sources += medications.map { med in
            let times = med.schedule.times.joined(separator: ", ")
            var text = "\(med.displayName). \(med.schedule.days.summary) at \(times)."
            if !med.instructions.isEmpty { text += " Instructions: \(med.instructions)." }
            if let refill = med.refillNote, !refill.isEmpty { text += " Refill: \(refill)." }
            if !med.active { text += " No longer taking it." }
            return KnowledgeSource(kind: .journal, id: med.id, title: "Medication: \(med.name)", text: text, date: med.updatedAt)
        }
        sources += appointments.map { appt in
            var text = "\(appt.title)"
            if !appt.provider.isEmpty { text += " with \(appt.provider)" }
            text += " on \(spoken(appt.startsAt, calendar: calendar))"
            if !appt.location.isEmpty { text += " at \(appt.location)" }
            text += "."
            if !appt.questions.isEmpty { text += " Questions to ask: " + appt.questions.joined(separator: "; ") + "." }
            if !appt.notes.isEmpty { text += " Notes: \(appt.notes)" }
            return KnowledgeSource(kind: .journal, id: appt.id, title: "Appointment: \(appt.title)", text: text, date: appt.startsAt)
        }
        sources += history.filter { !$0.raw.isEmpty }.map { item in
            KnowledgeSource(kind: .history, id: item.id, title: "You said on \(spoken(item.createdAt, calendar: calendar))",
                            text: item.output.isEmpty ? item.raw : "\(item.raw)\n\nLeafy: \(item.output)", date: item.createdAt)
        }
        return sources
    }

    /// "Tue 24 Nov, 9:10 AM"
    public static func spoken(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale.current
        formatter.setLocalizedDateFormatFromTemplate("EEEdMMMjmm")
        return formatter.string(from: date)
    }
}
