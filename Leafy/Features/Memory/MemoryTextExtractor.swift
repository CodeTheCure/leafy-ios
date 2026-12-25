import Compression
import Foundation
import LeafyCore
import PDFKit
import UIKit

/// Why a file couldn't become a document, in plain words.
enum MemoryImportError: LocalizedError, Equatable {
    case unreadable(String)
    case empty(String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let name):
            return "Leafy can't read “\(name)”. Try saving it as a PDF or a plain text file, then import it again."
        case .empty(let name):
            return "“\(name)” has no text Leafy can read. If it's a photo or a scan, use Scan paper instead."
        case .unsupported(let name):
            return "Leafy can't open files like “\(name)” yet. Text, Markdown, RTF, HTML, CSV, PDF and Word files work."
        }
    }
}

/// Turns imported files into plain text, entirely on this iPhone. Pure helpers are separate so
/// they can be tested without files.
enum MemoryTextExtractor {
    struct Result: Equatable {
        var kind: DocumentKind
        var text: String
    }

    /// Reads a file's text by its extension. Call off the main thread (PDFs can be slow).
    static func extract(data: Data, fileName: String) throws -> Result {
        let ext = (fileName as NSString).pathExtension.lowercased()
        let kind = DocumentKind.from(fileExtension: ext)
        let raw: String?
        switch kind {
        case .text: raw = decodeText(data)
        case .markdown: raw = decodeText(data).map(markdownToPlain)
        case .csv: raw = decodeText(data).map { csvToPlain($0, delimiter: ext == "tsv" ? "\t" : ",") }
        case .html: raw = decodeText(data).map(htmlToPlain)
        case .rtf: raw = rtfText(data)
        case .pdf: raw = pdfText(data)
        case .docx:
            guard ext == "docx" else { throw MemoryImportError.unsupported(fileName) }
            raw = docxText(data)
        default:
            // Unknown extension: accept it only if it is clearly text.
            guard let text = decodeText(data), looksLikeText(text) else { throw MemoryImportError.unsupported(fileName) }
            raw = text
        }
        guard let raw else { throw MemoryImportError.unreadable(fileName) }
        let text = normalize(raw)
        guard !text.isEmpty else { throw MemoryImportError.empty(fileName) }
        return Result(kind: kind == .other ? .text : kind, text: text)
    }

    /// A friendly default name: the file name without its extension.
    static func displayName(for fileName: String) -> String {
        let name = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        // ".md" is all extension: there's no name to keep.
        let isOnlyExtension = name.hasPrefix(".") && !name.dropFirst().contains(".")
        let base = isOnlyExtension ? "" : (name as NSString).deletingPathExtension
        let clean = base.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "Untitled document" : clean
    }

    // MARK: - Plain text

    /// UTF-8 (with or without BOM), UTF-16 with BOM, else Windows-1252.
    static func decodeText(_ data: Data) -> String? {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return String(data: data.dropFirst(3), encoding: .utf8) }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        return String(data: data, encoding: .windowsCP1252)
    }

    /// Mostly printable characters (rejects binary files with a text-like extension).
    static func looksLikeText(_ text: String) -> Bool {
        let sample = text.unicodeScalars.prefix(4_000)
        guard !sample.isEmpty else { return false }
        let control = sample.filter { $0.value < 32 && !["\n", "\r", "\t"].contains(Character($0)) }.count
        return Double(control) / Double(sample.count) < 0.02
    }

    /// `\r\n` → `\n`, trailing spaces trimmed, at most one blank line in a row.
    static func normalize(_ text: String) -> String {
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
        let lines = unified.components(separatedBy: "\n").map { $0.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression) }
        let joined = lines.joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        return joined.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Markdown

    /// Keeps the words, drops the syntax: headings, emphasis, code fences, links → their text.
    static func markdownToPlain(_ markdown: String) -> String {
        var lines: [String] = []
        for line in markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            var text = line
            if text.trimmingCharacters(in: .whitespaces).hasPrefix("```") { continue }
            if text.range(of: #"^\s*([-*_]\s*){3,}$"#, options: .regularExpression) != nil { continue }
            text = text.replacingOccurrences(of: #"^\s{0,3}#{1,6}\s+"#, with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: #"^\s*>\s?"#, with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: #"^(\s*)[-*+]\s+\[[ xX]\]\s+"#, with: "$1• ", options: .regularExpression)
            text = text.replacingOccurrences(of: #"^(\s*)[-*+]\s+"#, with: "$1• ", options: .regularExpression)
            text = text.replacingOccurrences(of: #"!\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            text = text.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            text = text.replacingOccurrences(of: #"(\*\*|__)(.+?)\1"#, with: "$2", options: .regularExpression)
            text = text.replacingOccurrences(of: #"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])"#, with: "$1", options: .regularExpression)
            text = text.replacingOccurrences(of: #"(?<![\w_])_(?!\s)(.+?)(?<!\s)_(?![\w_])"#, with: "$1", options: .regularExpression)
            text = text.replacingOccurrences(of: #"~~(.+?)~~"#, with: "$1", options: .regularExpression)
            text = text.replacingOccurrences(of: #"`([^`]*)`"#, with: "$1", options: .regularExpression)
            lines.append(text)
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - CSV

    /// Rows as readable lines ("Name · Dose · Time"), quotes and embedded commas handled.
    static func csvToPlain(_ csv: String, delimiter: Character = ",") -> String {
        csvRows(csv, delimiter: delimiter)
            .map { $0.map { $0.trimmingCharacters(in: .whitespaces) } }
            .filter { row in row.contains { !$0.isEmpty } }
            .map { $0.joined(separator: " · ") }
            .joined(separator: "\n")
    }

    static func csvRows(_ csv: String, delimiter: Character = ",") -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var iterator = Array(csv.replacingOccurrences(of: "\r\n", with: "\n")).makeIterator()
        var pending: Character? = iterator.next()
        while let character = pending {
            pending = iterator.next()
            if inQuotes {
                if character == "\"" {
                    if pending == "\"" {
                        field.append("\"")
                        pending = iterator.next()
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(character)
                }
                continue
            }
            switch character {
            case "\"" where field.isEmpty: inQuotes = true
            case delimiter:
                row.append(field)
                field = ""
            case "\n":
                row.append(field)
                rows.append(row)
                row = []
                field = ""
            default: field.append(character)
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    // MARK: - HTML

    /// Readable text from HTML: scripts and styles dropped, blocks become lines, entities decoded.
    static func htmlToPlain(_ html: String) -> String {
        var text = html
        let removals = [#"(?is)<!--.*?-->"#, #"(?is)<(script|style|head|noscript|template)\b[^>]*>.*?</\1\s*>"#]
        for pattern in removals {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)<li\b[^>]*>"#, with: "\n• ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)</?(p|div|section|article|header|footer|h[1-6]|ul|ol|table|tr|blockquote|pre)\b[^>]*>"#,
                                         with: "\n\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)</t[dh]\s*>"#, with: " · ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        text = decodeEntities(text)
        let lines = text.components(separatedBy: "\n").map {
            $0.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: #"\s*·\s*$"#, with: "", options: .regularExpression)
        }
        return lines.joined(separator: "\n").replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "–", "mdash": "—",
        "hellip": "…", "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“", "bull": "•", "middot": "·",
        "deg": "°", "copy": "©", "reg": "®", "trade": "™", "times": "×", "frac12": "½",
    ]

    /// `&amp;`, `&#39;`, `&#x2019;` … → characters (unknown entities are left as they are).
    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let pattern = try? NSRegularExpression(pattern: #"&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);"#)
        guard let pattern else { return text }
        let ns = text as NSString
        var result = ""
        var last = 0
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let name = ns.substring(with: match.range(at: 1))
            result += entityValue(name) ?? ns.substring(with: match.range)
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    private static func entityValue(_ name: String) -> String? {
        if name.hasPrefix("#x") || name.hasPrefix("#X") {
            return UInt32(name.dropFirst(2), radix: 16).flatMap { Unicode.Scalar($0) }.map { String(Character($0)) }
        }
        if name.hasPrefix("#") {
            return UInt32(name.dropFirst(), radix: 10).flatMap { Unicode.Scalar($0) }.map { String(Character($0)) }
        }
        return namedEntities[name.lowercased()]
    }

    // MARK: - RTF, PDF

    static func rtfText(_ data: Data) -> String? {
        let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: NSAttributedString.DocumentType.rtf]
        return (try? NSAttributedString(data: data, options: options, documentAttributes: nil))?.string
    }

    /// Text layer of a PDF, page by page. Scanned PDFs without text return "" (→ "no text" message).
    static func pdfText(_ data: Data) -> String? {
        guard let document = PDFDocument(data: data) else { return nil }
        if document.isLocked { return nil }
        let pages = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }
        return pages.joined(separator: "\n\n")
    }

    // MARK: - Word (.docx), best effort

    /// Reads `word/document.xml` from the .docx zip and keeps paragraphs, tabs and line breaks.
    static func docxText(_ data: Data) -> String? {
        guard let xmlData = MemoryZip.entry(named: "word/document.xml", in: data),
              let xml = String(data: xmlData, encoding: .utf8) else { return nil }
        return wordXMLToPlain(xml)
    }

    static func wordXMLToPlain(_ xml: String) -> String {
        var text = xml
        text = text.replacingOccurrences(of: #"<w:tab\s*/>"#, with: "\t", options: .regularExpression)
        text = text.replacingOccurrences(of: #"<w:(br|cr)\b[^>]*/>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"</w:p>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        return decodeEntities(text)
    }
}

/// Just enough of the zip format to pull one file out of a .docx (stored or deflated entries).
enum MemoryZip {
    private static let endOfCentralDirectory: UInt32 = 0x0605_4b50
    private static let centralHeader: UInt32 = 0x0201_4b50
    private static let localHeader: UInt32 = 0x0403_4b50
    /// Refuse to inflate anything larger than this (a .docx body is far smaller).
    static let maxEntryBytes = 64 * 1024 * 1024

    static func entry(named name: String, in data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard let eocd = findEndOfCentralDirectory(bytes) else { return nil }
        let count = Int(read16(bytes, eocd + 10) ?? 0)
        guard var cursor = read32(bytes, eocd + 16).map(Int.init) else { return nil }
        for _ in 0..<count {
            guard read32(bytes, cursor) == centralHeader,
                  let method = read16(bytes, cursor + 10),
                  let compressedSize = read32(bytes, cursor + 20).map(Int.init),
                  let size = read32(bytes, cursor + 24).map(Int.init),
                  let nameLength = read16(bytes, cursor + 28).map(Int.init),
                  let extraLength = read16(bytes, cursor + 30).map(Int.init),
                  let commentLength = read16(bytes, cursor + 32).map(Int.init),
                  let localOffset = read32(bytes, cursor + 42).map(Int.init),
                  cursor + 46 + nameLength <= bytes.count else { return nil }
            let entryName = String(decoding: bytes[(cursor + 46)..<(cursor + 46 + nameLength)], as: UTF8.self)
            if entryName == name {
                return payload(bytes, localOffset: localOffset, method: method, compressedSize: compressedSize, size: size)
            }
            cursor += 46 + nameLength + extraLength + commentLength
        }
        return nil
    }

    private static func payload(_ bytes: [UInt8], localOffset: Int, method: UInt16, compressedSize: Int, size: Int) -> Data? {
        guard read32(bytes, localOffset) == localHeader,
              let nameLength = read16(bytes, localOffset + 26).map(Int.init),
              let extraLength = read16(bytes, localOffset + 28).map(Int.init) else { return nil }
        let start = localOffset + 30 + nameLength + extraLength
        guard start + compressedSize <= bytes.count, size <= maxEntryBytes else { return nil }
        let compressed = Array(bytes[start..<(start + compressedSize)])
        switch method {
        case 0: return Data(compressed)
        case 8: return inflate(compressed, expectedSize: size)
        default: return nil
        }
    }

    /// Raw DEFLATE (Apple's `COMPRESSION_ZLIB` is RFC 1951 without the zlib header).
    static func inflate(_ compressed: [UInt8], expectedSize: Int) -> Data? {
        guard expectedSize > 0 else { return Data() }
        var output = [UInt8](repeating: 0, count: expectedSize)
        let written = compressed.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { destination in
                compression_decode_buffer(destination.baseAddress!, expectedSize, source.baseAddress!, compressed.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        return Data(output.prefix(written))
    }

    private static func findEndOfCentralDirectory(_ bytes: [UInt8]) -> Int? {
        guard bytes.count >= 22 else { return nil }
        let lowest = max(0, bytes.count - 22 - 65_535)
        var index = bytes.count - 22
        while index >= lowest {
            if read32(bytes, index) == endOfCentralDirectory { return index }
            index -= 1
        }
        return nil
    }

    private static func read16(_ bytes: [UInt8], _ offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= bytes.count else { return nil }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    private static func read32(_ bytes: [UInt8], _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        return UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
    }
}
