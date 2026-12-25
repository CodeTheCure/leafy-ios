import Foundation
import LeafyCore
import Testing

@Suite("Text tokens, BM25 and knowledge search")
struct CoreSearchTests {
    @Test func tokenizeDropsStopwordsAndStems() {
        #expect(TextTokens.tokenize("I'm feeling the tingling in my fingers") == ["feel", "tingl", "finger"])
        #expect(TextTokens.tokenize("the and of a") == [])
        #expect(TextTokens.tokenize("Dr. Rao's notes, 2 cycles") == ["dr", "rao", "note", "2", "cycle"])
    }

    @Test func wordsKeepApostrophesAndUnicode() {
        #expect(TextTokens.words("It’s Zoë's café") == ["it's", "zoë's", "café"])
        #expect(TextTokens.words("rock'n'roll 42") == ["rock'n'roll", "42"])
    }

    @Test func stemRules() {
        #expect(TextTokens.stem("therapies") == "therapy")
        #expect(TextTokens.stem("classes") == "class")
        #expect(TextTokens.stem("running") == "run")
        #expect(TextTokens.stem("stopped") == "stop")
        #expect(TextTokens.stem("agreed") == "agreed")
        #expect(TextTokens.stem("nausea") == "nausea")
        #expect(TextTokens.stem("bus") == "bus")
    }

    @Test func bm25RanksTheMostSpecificDocumentFirst() {
        let docs = [
            BM25.Doc(meta: "general", tokens: TextTokens.tokenize("Chemo days are tiring. Rest and drink water.")),
            BM25.Doc(meta: "nausea", tokens: TextTokens.tokenize("Nausea plan: take ondansetron before chemo. Nausea eases by day three.")),
            BM25.Doc(meta: "unrelated", tokens: TextTokens.tokenize("Grocery list: apples, bread, tea.")),
        ]
        let stats = BM25.stats(docs)
        let ranked = BM25.rank(docs, queryTerms: TextTokens.tokenize("what helps with nausea"), stats: stats)
        #expect(ranked.first?.doc.meta == "nausea")
        #expect(!ranked.contains { $0.doc.meta == "unrelated" })
    }

    @Test func bm25IdfMatchesTheFormula() {
        let docs = [BM25.Doc(meta: 1, tokens: ["a", "b"]), BM25.Doc(meta: 2, tokens: ["b"])]
        let stats = BM25.stats(docs)
        #expect(abs(BM25.idf(stats, "a") - log(1 + (2 - 1 + 0.5) / (1 + 0.5))) < 1e-12)
        #expect(stats.avgLength == 1.5)
        #expect(BM25.rank(docs, queryTerms: [], stats: stats).isEmpty)
    }

    @Test func bm25PrefersShorterDocsAtEqualTf() {
        let docs = [
            BM25.Doc(meta: "long", tokens: ["fatigue"] + Array(repeating: "filler", count: 30)),
            BM25.Doc(meta: "short", tokens: ["fatigue", "rest"]),
        ]
        let ranked = BM25.rank(docs, queryTerms: ["fatigue"], stats: BM25.stats(docs))
        #expect(ranked.map(\.doc.meta) == ["short", "long"])
    }

    @Test func knowledgeIndexCitesNotesFactsAndJournal() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let sources = KnowledgeSources.build(
            notes: [Note(title: "Chemo schedule", body: "Cycle 4 infusion is on Tuesday at 9.", createdAt: now)],
            facts: [Fact(category: .careTeam, label: "Oncologist", value: "Dr. Rao at City Cancer Center", createdAt: now)],
            symptoms: [SymptomLog(symptom: "Headache", severity: 6, occurredAt: now, createdAt: now)],
            medications: [Medication(name: "Ondansetron", dose: "8 mg", schedule: MedicationSchedule(times: ["08:00", "20:00"]), instructions: "For nausea", createdAt: now)],
            now: now)
        let index = KnowledgeIndex(sources: sources)
        #expect(index.search("who is my oncologist").first?.source.kind == .fact)
        #expect(index.search("when is my infusion").first?.source.title == "Chemo schedule")
        #expect(index.search("headache").first?.source.kind == .journal)
        #expect(index.search("ondansetron nausea").first?.citation.title == "Medication: Ondansetron")
        #expect(index.search("the of and").isEmpty)
    }

    @Test func chunksRespectSizeAndOverlap() {
        let paragraph = (1...60).map { "Sentence number \($0) is here." }.joined(separator: " ")
        let chunks = Passages.chunk(paragraph)
        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { $0.count <= Passages.chunkSize + Passages.chunkOverlap })
        #expect(Passages.chunk("Short text.") == ["Short text."])
    }

    @Test func snippetCentersOnQueryTerms() {
        let text = String(repeating: "Lorem ipsum dolor sit amet. ", count: 20) + "The port flush is on Friday." + String(repeating: " Consectetur adipiscing elit.", count: 20)
        let snippet = Passages.snippet(text, queryTerms: TextTokens.tokenize("port flush"))
        #expect(snippet.contains("port flush"))
        #expect(snippet.count <= 162)
    }

    @Test func speechMetricsPortMatchesDesktopRules() {
        #expect(SpeechMetrics.countFillers("Um, I think, like, you know, it was uh fine") == 4)
        #expect(SpeechMetrics.countFillers("I went to the ER") == 0)
        #expect(SpeechMetrics.countRepetitions(["i", "i", "think"]) == 1)
        #expect(SpeechMetrics.countRepetitions(["i", "went", "i", "went", "home"]) == 1)
        #expect(SpeechMetrics.editDistance(["a", "b", "c"], ["a", "c"]) == 1)
        #expect(SpeechMetrics.movingTypeTokenRatio(["a", "b", "a", "b"]) == 0.5)
        #expect(SpeechMetrics.wordsPerMinute(words: 30, speechMs: 0, durationMs: 12_000) == 150)
        #expect(SpeechMetrics.wordsPerMinute(words: 30, speechMs: 0, durationMs: 500) == 0)
        #expect(SpeechMetrics.session(raw: "too short", createdAt: Date(), durationMs: 1000, speechMs: 0) == nil)
    }
}
