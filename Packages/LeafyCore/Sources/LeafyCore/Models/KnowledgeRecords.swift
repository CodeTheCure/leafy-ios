import Foundation

// Shapes match the desktop TypeScript types in Rivertide `app/src/shared/types.ts`.

// MARK: - Notes

public struct NoteSource: OpenStringEnum {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let voice: NoteSource = "voice"
    public static let manual: NoteSource = "manual"
    public static let agent: NoteSource = "agent"
}

public struct Note: LeafyRecord {
    public static let collection = SyncCollection.notes
    public var id: String
    public var title: String
    public var body: String
    public var pinned: Bool
    public var source: NoteSource
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: String = LeafyIds.make(), title: String, body: String, pinned: Bool = false,
                source: NoteSource = .manual, createdAt: Date = Date(), updatedAt: Date? = nil) {
        self.id = id
        self.title = title
        self.body = body
        self.pinned = pinned
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    /// A short title from the first words of a body ("Ask about the tingling in my…").
    public static func title(from body: String, maxWords: Int = 6) -> String {
        let words = body.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        guard !words.isEmpty else { return "Untitled note" }
        let head = words.prefix(maxWords).joined(separator: " ")
        let trimmed = head.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?"))
        return words.count > maxWords ? "\(trimmed)…" : trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }
}

// MARK: - Facts

public struct FactCategory: OpenStringEnum {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let symptom: FactCategory = "symptom"
    public static let medication: FactCategory = "medication"
    public static let diagnosis: FactCategory = "diagnosis"
    public static let treatment: FactCategory = "treatment"
    public static let appointment: FactCategory = "appointment"
    public static let careTeam: FactCategory = "care-team"
    public static let goal: FactCategory = "goal"
    public static let feeling: FactCategory = "feeling"
    public static let preference: FactCategory = "preference"
    public static let person: FactCategory = "person"
    public static let other: FactCategory = "other"

    public static let all: [FactCategory] = [
        .symptom, .medication, .diagnosis, .treatment, .appointment, .careTeam, .goal, .feeling,
        .preference, .person, .other,
    ]

    /// Display label, matching the desktop knowledge page.
    public var label: String {
        switch rawValue {
        case "symptom": return "Symptoms"
        case "medication": return "Medications"
        case "diagnosis": return "Diagnosis"
        case "treatment": return "Treatment"
        case "appointment": return "Appointments"
        case "care-team": return "Care team"
        case "goal": return "Goals"
        case "feeling": return "Feelings"
        case "preference": return "Preferences"
        case "person": return "People"
        default: return "Other"
        }
    }

    /// Best category for a loose spoken word ("doctor" → care team).
    public static func guess(_ text: String) -> FactCategory {
        let lower = text.lowercased()
        let table: [(String, FactCategory)] = [
            ("doctor", .careTeam), ("nurse", .careTeam), ("oncologist", .careTeam), ("care team", .careTeam),
            ("medic", .medication), ("pill", .medication), ("dose", .medication), ("drug", .medication),
            ("symptom", .symptom), ("pain", .symptom), ("nausea", .symptom), ("diagnos", .diagnosis),
            ("cancer", .diagnosis), ("chemo", .treatment), ("radiation", .treatment), ("treatment", .treatment),
            ("appointment", .appointment), ("visit", .appointment), ("goal", .goal), ("feel", .feeling),
            ("prefer", .preference), ("like", .preference), ("wife", .person), ("husband", .person),
            ("daughter", .person), ("son", .person), ("friend", .person), ("mom", .person), ("dad", .person),
        ]
        return table.first { lower.contains($0.0) }?.1 ?? .other
    }
}

public struct FactSource: OpenStringEnum {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let dictation: FactSource = "dictation"
    public static let chat: FactSource = "chat"
    public static let manual: FactSource = "manual"
    public static let onboarding: FactSource = "onboarding"
    public static let agent: FactSource = "agent"
}

public struct Fact: LeafyRecord {
    public static let collection = SyncCollection.facts
    public static let nullableKeys: Set<String> = ["sourceRef"]
    public var id: String
    public var category: FactCategory
    /// 2–5 words, e.g. "Oxaliplatin".
    public var label: String
    /// One or two sentences in the person's own terms.
    public var value: String
    public var source: FactSource
    public var sourceRef: String?
    public var pinned: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: String = LeafyIds.make(), category: FactCategory, label: String, value: String,
                source: FactSource = .manual, sourceRef: String? = nil, pinned: Bool = false,
                createdAt: Date = Date(), updatedAt: Date? = nil) {
        self.id = id
        self.category = category
        self.label = label
        self.value = value
        self.source = source
        self.sourceRef = sourceRef
        self.pinned = pinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }
}

// MARK: - Dictionary

public struct DictionarySource: OpenStringEnum {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let manual: DictionarySource = "manual"
    public static let learned: DictionarySource = "learned"
}

public struct DictionaryEntry: LeafyRecord {
    public static let collection = SyncCollection.dictionary
    public var id: String
    /// The correct spelling, e.g. "Oxaliplatin".
    public var term: String
    /// Common mis-hearings it should replace, e.g. ["ox ally platin"].
    public var replaces: [String]
    public var note: String
    public var source: DictionarySource
    public var uses: Int
    public var createdAt: Date

    public init(id: String = LeafyIds.make(), term: String, replaces: [String] = [], note: String = "",
                source: DictionarySource = .manual, uses: Int = 0, createdAt: Date = Date()) {
        self.id = id
        self.term = term
        self.replaces = replaces
        self.note = note
        self.source = source
        self.uses = uses
        self.createdAt = createdAt
    }
}

// MARK: - Documents

public struct DocumentKind: OpenStringEnum {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let text: DocumentKind = "text"
    public static let markdown: DocumentKind = "markdown"
    public static let pdf: DocumentKind = "pdf"
    public static let html: DocumentKind = "html"
    public static let rtf: DocumentKind = "rtf"
    public static let docx: DocumentKind = "docx"
    public static let csv: DocumentKind = "csv"
    public static let other: DocumentKind = "other"

    public static func from(fileExtension ext: String) -> DocumentKind {
        switch ext.lowercased() {
        case "txt", "text": return .text
        case "md", "markdown": return .markdown
        case "pdf": return .pdf
        case "html", "htm": return .html
        case "rtf": return .rtf
        case "docx", "doc": return .docx
        case "csv", "tsv": return .csv
        default: return .other
        }
    }
}

/// `DocumentMeta & { text }` — the `documents` collection.
public struct LeafyDocument: LeafyRecord {
    public static let collection = SyncCollection.documents
    public static let nullableKeys: Set<String> = ["sourcePath"]
    public var id: String
    public var name: String
    public var kind: DocumentKind
    public var chars: Int
    public var createdAt: Date
    public var sourcePath: String?
    public var text: String

    public init(id: String = LeafyIds.make(), name: String, kind: DocumentKind, text: String,
                createdAt: Date = Date(), sourcePath: String? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.text = text
        self.chars = text.count
        self.createdAt = createdAt
        self.sourcePath = sourcePath
    }
}

// MARK: - Profile & secrets

public struct Profile: LeafyRecord {
    public static let collection = SyncCollection.profile
    public static let recordId = "profile"
    public var id: String
    public var name: String
    public var updatedAt: Date

    public init(name: String, updatedAt: Date = Date()) {
        self.id = Profile.recordId
        self.name = name
        self.updatedAt = updatedAt
    }
}

/// `{ id: 'secret:<providerId>', providerId, value }` — AI keys, synced only when the person opts in.
public struct SecretRecord: LeafyRecord {
    public static let collection = SyncCollection.secrets
    public var id: String
    public var providerId: String
    public var value: String

    public init(providerId: String, value: String) {
        self.id = "secret:\(providerId)"
        self.providerId = providerId
        self.value = value
    }
}
