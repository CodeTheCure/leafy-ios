import Compression
import Foundation
@testable import Leafy
import LeafyCore
import Testing

@Suite("Memory — text extraction, fact grouping and memory helpers")
@MainActor
struct MemoryTests {
    // MARK: Plain text

    @Test func decodesUTF8WithAndWithoutBOMAndUTF16() {
        #expect(MemoryTextExtractor.decodeText(Data("héllo".utf8)) == "héllo")
        #expect(MemoryTextExtractor.decodeText(Data([0xEF, 0xBB, 0xBF]) + Data("hi".utf8)) == "hi")
        let utf16 = "Dose: 8 mg".data(using: .utf16)!
        #expect(MemoryTextExtractor.decodeText(utf16) == "Dose: 8 mg")
    }

    @Test func normalizeCollapsesBlankLinesAndLineEndings() {
        let messy = "Line one  \r\n\r\n\r\n\r\nLine two\t\n\n\n"
        #expect(MemoryTextExtractor.normalize(messy) == "Line one\n\nLine two")
    }

    @Test func plainTextFileImportsAsText() throws {
        let result = try MemoryTextExtractor.extract(data: Data("Take with food.\n".utf8), fileName: "Instructions.txt")
        #expect(result == .init(kind: .text, text: "Take with food."))
    }

    @Test func emptyAndUnsupportedFilesExplainThemselves() {
        #expect(throws: MemoryImportError.empty("blank.txt")) {
            try MemoryTextExtractor.extract(data: Data("   \n".utf8), fileName: "blank.txt")
        }
        #expect(throws: MemoryImportError.unsupported("photo.heic")) {
            try MemoryTextExtractor.extract(data: Data([0x00, 0x01, 0x02, 0x03, 0x00, 0xFF]), fileName: "photo.heic")
        }
        #expect(throws: MemoryImportError.unsupported("old.doc")) {
            try MemoryTextExtractor.extract(data: Data("x".utf8), fileName: "old.doc")
        }
    }

    @Test func displayNameDropsTheExtension() {
        #expect(MemoryTextExtractor.displayName(for: "Care sheet.pdf") == "Care sheet")
        #expect(MemoryTextExtractor.displayName(for: ".md") == "Untitled document")
    }

    // MARK: Markdown

    @Test func markdownKeepsWordsAndDropsSyntax() {
        let markdown = """
        # Chemo days
        > Bring **the blue blanket** and _water_.

        - [ ] Ask about [tingling](https://example.org)
        * Snacks: `crackers`
        ```
        ---
        ![Map](map.png) ~~old~~ new
        """
        let plain = MemoryTextExtractor.markdownToPlain(markdown)
        #expect(plain == """
        Chemo days
        Bring the blue blanket and water.

        • Ask about tingling
        • Snacks: crackers
        Map old new
        """)
    }

    @Test func markdownLeavesSnakeCaseAndMathAlone() {
        #expect(MemoryTextExtractor.markdownToPlain("file_name_here and 2 * 3 * 4") == "file_name_here and 2 * 3 * 4")
    }

    // MARK: CSV

    @Test func csvBecomesReadableLinesWithQuotesHandled() {
        let csv = "Medicine,Dose,Notes\r\nOndansetron,8 mg,\"For nausea, with water\"\nVitamin D,1000 IU,\"Says \"\"daily\"\"\"\n,,\n"
        #expect(MemoryTextExtractor.csvToPlain(csv) == """
        Medicine · Dose · Notes
        Ondansetron · 8 mg · For nausea, with water
        Vitamin D · 1000 IU · Says "daily"
        """)
    }

    @Test func csvKeepsLineBreaksInsideQuotedFields() {
        let rows = MemoryTextExtractor.csvRows("a,\"line one\nline two\"\nb,c")
        #expect(rows == [["a", "line one\nline two"], ["b", "c"]])
    }

    @Test func tsvUsesTabs() throws {
        let result = try MemoryTextExtractor.extract(data: Data("Day\tSymptom\nMon\tTired".utf8), fileName: "log.tsv")
        #expect(result == .init(kind: .csv, text: "Day · Symptom\nMon · Tired"))
    }

    // MARK: HTML

    @Test func htmlStripsTagsScriptsAndDecodesEntities() {
        let html = """
        <html><head><title>Ignore me</title><style>p{color:red}</style></head>
        <body><h1>After&nbsp;treatment</h1><script>alert('x')</script>
        <p>Call if your temperature is 38&deg;C &amp; up.</p>
        <ul><li>Rest</li><li>Drink &#8220;water&#8221;</li></ul><!-- hidden -->
        <table><tr><td>Mon</td><td>Infusion</td></tr></table></body></html>
        """
        let plain = MemoryTextExtractor.htmlToPlain(html)
        #expect(plain.hasPrefix("After treatment"))
        #expect(plain.contains("Call if your temperature is 38°C & up."))
        #expect(plain.contains("• Rest"))
        #expect(plain.contains("• Drink “water”"))
        #expect(plain.contains("Mon · Infusion"))
        #expect(!plain.contains("alert"))
        #expect(!plain.contains("Ignore me"))
        #expect(!plain.contains("color:red"))
        #expect(!plain.contains("hidden"))
        #expect(!plain.contains("<"))
    }

    @Test func entityDecodingHandlesNumericAndUnknown() {
        #expect(MemoryTextExtractor.decodeEntities("&#x2019;&#39;&lt;&unknown;") == "’'<&unknown;")
    }

    // MARK: RTF and Word

    @Test func rtfReadsItsText() throws {
        let rtf = #"{\rtf1\ansi{\fonttbl\f0\fswiss Helvetica;}\f0\pard Take \b two\b0  tablets.\par}"#
        let result = try MemoryTextExtractor.extract(data: Data(rtf.utf8), fileName: "note.rtf")
        #expect(result.kind == .rtf)
        #expect(result.text == "Take two tablets.")
    }

    @Test func wordXMLKeepsParagraphsTabsAndBreaks() {
        let xml = #"<w:document><w:body><w:p><w:r><w:t>Line &amp; one</w:t><w:tab/><w:t>tabbed</w:t></w:r></w:p><w:p><w:r><w:t>Two</w:t><w:br/><w:t>Three</w:t></w:r></w:p></w:body></w:document>"#
        #expect(MemoryTextExtractor.wordXMLToPlain(xml) == "Line & one\ttabbed\nTwo\nThree\n")
    }

    @Test func docxStoredAndDeflatedEntriesAreRead() throws {
        let xml = #"<w:document><w:body><w:p><w:r><w:t>Ask Dr. Rao about tingling.</w:t></w:r></w:p></w:body></w:document>"#
        for compress in [false, true] {
            let zip = MemoryTests.zip(entries: [("[Content_Types].xml", Data("<Types/>".utf8)),
                                                ("word/document.xml", Data(xml.utf8))], deflate: compress)
            let result = try MemoryTextExtractor.extract(data: zip, fileName: "Questions.docx")
            #expect(result == .init(kind: .docx, text: "Ask Dr. Rao about tingling."))
        }
    }

    @Test func brokenDocxSaysItCantBeRead() {
        #expect(throws: MemoryImportError.unreadable("Broken.docx")) {
            try MemoryTextExtractor.extract(data: Data("not a zip".utf8), fileName: "Broken.docx")
        }
    }

    // MARK: Fact grouping

    @Test func factsGroupInCategoryOrderWithPinnedFirst() {
        let old = Date(timeIntervalSince1970: 1_000)
        let new = Date(timeIntervalSince1970: 2_000)
        let facts = [
            Fact(id: "goal", category: .goal, label: "Walk", value: "Daily", createdAt: new),
            Fact(id: "care-old", category: .careTeam, label: "Nurse", value: "Ana", createdAt: new),
            Fact(id: "care-pinned", category: .careTeam, label: "Oncologist", value: "Dr. Rao", pinned: true, createdAt: old),
            Fact(id: "symptom", category: .symptom, label: "Tingling", value: "Fingers", createdAt: old),
            Fact(id: "custom", category: FactCategory(rawValue: "hobby"), label: "Knitting", value: "Calms me", createdAt: old),
        ]
        let groups = MemoryFactGroups.group(facts)
        #expect(groups.map(\.category) == [.symptom, .careTeam, .goal, .other])
        #expect(groups[1].facts.map(\.id) == ["care-pinned", "care-old"])
        #expect(groups.last?.facts.map(\.id) == ["custom"])
        #expect(groups.map(\.category.label) == ["Symptoms", "Care team", "Goals", "Other"])
    }

    @Test func factSearchMatchesLabelValueOrCategory() {
        let facts = [
            Fact(id: "a", category: .careTeam, label: "Oncologist", value: "Dr. Rao"),
            Fact(id: "b", category: .goal, label: "Walk", value: "Every morning"),
        ]
        #expect(MemoryFactGroups.group(facts, query: "rao").flatMap(\.facts).map(\.id) == ["a"])
        #expect(MemoryFactGroups.group(facts, query: "GOALS").flatMap(\.facts).map(\.id) == ["b"])
        #expect(MemoryFactGroups.group(facts, query: "nothing").isEmpty)
    }

    // MARK: Dictionary, documents, notes, reminders

    @Test func dictionaryMisHearingsAreTrimmedAndUnique() {
        var list = MemoryDictionaryEdits.adding("  ox ally platin ", to: [], term: "Oxaliplatin")
        list = MemoryDictionaryEdits.adding("OX ALLY PLATIN", to: list, term: "Oxaliplatin")
        list = MemoryDictionaryEdits.adding("oxaliplatin", to: list, term: "Oxaliplatin")
        list = MemoryDictionaryEdits.adding("", to: list, term: "Oxaliplatin")
        #expect(list == ["ox ally platin"])
    }

    @Test func documentParagraphsSplitAndSearchHighlights() {
        let text = "First paragraph about nausea.\n\nSecond about tingling.\n\n" + String(repeating: "word ", count: 1_000)
        let paragraphs = MemoryDocumentText.paragraphs(text, maxChars: 2_000)
        #expect(paragraphs.count == 5)
        #expect(paragraphs.allSatisfy { $0.text.count <= 2_000 && !$0.text.isEmpty })
        #expect(paragraphs.map(\.offset) == Array(0..<paragraphs.count))
        let matches = MemoryDocumentText.matching(paragraphs, query: "TINGLING")
        #expect(matches.map(\.text) == ["Second about tingling."])
        let highlighted = MemoryDocumentText.highlighted("Tingling and tingling", query: "tingling")
        #expect(String(highlighted.characters) == "Tingling and tingling")
        #expect(highlighted.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.count == 2)
    }

    @Test func largeDocumentsAreFlaggedAsLocalOnly() {
        let small = LeafyDocument(name: "Small", kind: .text, text: "hello")
        let large = LeafyDocument(name: "Large", kind: .text, text: String(repeating: "a", count: RecordCodec.maxSyncedBytes + 10))
        #expect(!MemoryDocumentSize.isTooLargeToSync(small))
        #expect(MemoryDocumentSize.isTooLargeToSync(large))
        #expect(MemoryDocumentSize.words("one two  three") == "3 words")
    }

    @Test func noteTitleIsOptional() {
        let note = NotesDraft.note(id: "n", title: "  ", body: " ask about the tingling in my fingers after cycle three ",
                                   pinned: true, existing: nil)
        #expect(note.title == "Ask about the tingling in my…")
        #expect(note.body == "ask about the tingling in my fingers after cycle three")
        #expect(note.pinned)
        let titled = NotesDraft.note(id: "n", title: "Questions", body: "x", pinned: false, existing: note)
        #expect(titled.title == "Questions")
        #expect(titled.createdAt == note.createdAt)
    }

    @Test func noteSearchMatchesWordsThenFallsBackToRankedSearch() {
        let notes = [Note(id: "a", title: "Headache", body: "After a long day"), Note(id: "b", title: "Groceries", body: "Tea")]
        #expect(NotesSearch.filter(notes, query: "LONG day").map(\.id) == ["a"])
        #expect(NotesSearch.filter(notes, query: "headaches").map(\.id) == ["a"])
        #expect(NotesSearch.filter(notes, query: "").count == 2)
    }

    @Test func markingRemindersDone() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let once = Reminder(text: "Water", dueAt: now.addingTimeInterval(-60))
        let done = once.markedDone(at: now, calendar: calendar)
        #expect(done.status == .fired)
        #expect(done.firedAt == now)
        #expect(ReminderActions.markNotDone(done).status == .scheduled)
        #expect(ReminderActions.markNotDone(done).firedAt == nil)

        let daily = Reminder(text: "Pills", dueAt: now.addingTimeInterval(-60), repeatRule: .daily)
        let rolled = daily.markedDone(at: now, calendar: calendar)
        #expect(rolled.status == .scheduled)
        #expect(rolled.dueAt > now)
        #expect(rolled.dueAt.timeIntervalSince(daily.dueAt) == 86_400)

        let groups = ReminderGroups(reminders: [done, rolled])
        #expect(groups.upcoming.map(\.id) == [rolled.id])
        #expect(groups.done.map(\.id) == [done.id])
    }

    @Test func apiKeyChecks() {
        #expect(SettingsKeyRules.validate("  ", provider: .claude) == .failure(.empty))
        #expect(SettingsKeyRules.validate("sk-ant- abc", provider: .claude) == .failure(.hasSpaces))
        #expect(SettingsKeyRules.validate("sk-ant-short", provider: .claude) == .failure(.tooShort))
        let good = "sk-ant-" + String(repeating: "x", count: 30)
        #expect(SettingsKeyRules.validate(" \(good)\n", provider: .claude) == .success(.init(key: good)))
        guard case .success(let odd) = SettingsKeyRules.validate(good, provider: .groq) else {
            Issue.record("Expected a saved key with a warning")
            return
        }
        #expect(odd.warning?.contains("gsk_") == true)
        #expect(SettingsKeyRules.masked("abcdefgh1234") == "•••• 1234")
    }

    @Test func exportFileNameUsesTheDate() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = Date(timeIntervalSince1970: 1_795_651_200) // 2026-11-26 UTC
        #expect(SettingsExport.fileName(now: date, calendar: calendar) == "Leafy export 2026-11-26.json")
    }

    // MARK: Zip builder for the .docx tests

    static func zip(entries: [(String, Data)], deflate: Bool) -> Data {
        var local = Data()
        var central = Data()
        let method: UInt16 = deflate ? 8 : 0
        for (name, content) in entries {
            let payload: Data = deflate ? MemoryTests.rawDeflate(content) : content
            let offset = UInt32(local.count)
            let nameBytes = Data(name.utf8)
            let sizes: [Data] = [le32(0), le32(UInt32(payload.count)), le32(UInt32(content.count))]
            let localParts: [Data] = [le32(0x0403_4b50), le16(20), le16(0), le16(method), le16(0), le16(0)]
                + sizes + [le16(UInt16(nameBytes.count)), le16(0), nameBytes, payload]
            let centralParts: [Data] = [le32(0x0201_4b50), le16(20), le16(20), le16(0), le16(method), le16(0), le16(0)]
                + sizes + [le16(UInt16(nameBytes.count)), le16(0), le16(0), le16(0), le16(0), le32(0), le32(offset), nameBytes]
            local.append(joined(localParts))
            central.append(joined(centralParts))
        }
        let endParts: [Data] = [le32(0x0605_4b50), le16(0), le16(0), le16(UInt16(entries.count)), le16(UInt16(entries.count)),
                                le32(UInt32(central.count)), le32(UInt32(local.count)), le16(0)]
        return joined([local, central, joined(endParts)])
    }

    static func joined(_ parts: [Data]) -> Data {
        parts.reduce(into: Data()) { $0.append($1) }
    }

    static func rawDeflate(_ data: Data) -> Data {
        let source = [UInt8](data)
        let capacity = source.count + 1_024
        var destination = [UInt8](repeating: 0, count: capacity)
        let written = compression_encode_buffer(&destination, capacity, source, source.count, nil, COMPRESSION_ZLIB)
        return Data(destination.prefix(written))
    }

    static func le16(_ value: UInt16) -> Data { Data([UInt8(value & 0xff), UInt8(value >> 8)]) }
    static func le32(_ value: UInt32) -> Data {
        Data([UInt8(value & 0xff), UInt8((value >> 8) & 0xff), UInt8((value >> 16) & 0xff), UInt8(value >> 24)])
    }
}
