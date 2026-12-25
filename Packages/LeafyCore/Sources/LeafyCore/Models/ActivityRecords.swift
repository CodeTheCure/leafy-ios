import Foundation

// MARK: - Reminders

public struct ReminderKind: OpenStringEnum {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let reminder: ReminderKind = "reminder"
    public static let timer: ReminderKind = "timer"
}

public struct ReminderRepeat: OpenStringEnum {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let none: ReminderRepeat = "none"
    public static let daily: ReminderRepeat = "daily"
    public static let weekly: ReminderRepeat = "weekly"
    /// Every `Reminder.everyHours` hours.
    public static let hours: ReminderRepeat = "hours"
}

public struct ReminderStatus: OpenStringEnum {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let scheduled: ReminderStatus = "scheduled"
    public static let fired: ReminderStatus = "fired"
    public static let cancelled: ReminderStatus = "cancelled"
    public static let missed: ReminderStatus = "missed"
}

public struct Reminder: LeafyRecord {
    public static let collection = SyncCollection.reminders
    public static let nullableKeys: Set<String> = ["firedAt"]
    public static let optionalKeys: Set<String> = ["everyHours"]
    public var id: String
    public var kind: ReminderKind
    public var text: String
    public var dueAt: Date
    public var repeatRule: ReminderRepeat
    /// 1–24, only for `repeatRule == .hours`. Left out of the JSON when nil, as on the Mac.
    public var everyHours: Int?
    public var status: ReminderStatus
    public var createdAt: Date
    public var firedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, kind, text, dueAt, everyHours, status, createdAt, firedAt
        case repeatRule = "repeat"
    }

    public init(id: String = LeafyIds.make(), kind: ReminderKind = .reminder, text: String, dueAt: Date,
                repeatRule: ReminderRepeat = .none, everyHours: Int? = nil, status: ReminderStatus = .scheduled,
                createdAt: Date = Date(), firedAt: Date? = nil) {
        self.id = id
        self.kind = kind
        self.text = text
        self.dueAt = dueAt
        self.repeatRule = repeatRule
        self.everyHours = everyHours
        self.status = status
        self.createdAt = createdAt
        self.firedAt = firedAt
    }

    /// Still waiting to go off.
    public var isPending: Bool { status == .scheduled }

    /// Goes off again after it has gone off.
    public var isRepeating: Bool { step != nil }

    private var step: (component: Calendar.Component, value: Int)? {
        switch repeatRule {
        case .daily: return (.day, 1)
        case .weekly: return (.day, 7)
        case .hours: return everyHours.flatMap { (1...24).contains($0) ? (.hour, $0) : nil }
        default: return nil
        }
    }

    /// The next due time: `dueAt` while it is still ahead, or the first repeat after `now`.
    /// Steps in calendar days, so 9:00 stays 9:00 across daylight-saving changes.
    public func nextDue(after now: Date, calendar: Calendar = .current) -> Date {
        guard let step, dueAt <= now else { return dueAt }
        let elapsed = calendar.dateComponents([step.component], from: dueAt, to: now).value(for: step.component) ?? 0
        let firstRepeat = max(1, elapsed / step.value)
        for count in firstRepeat...(firstRepeat + 2) {
            guard let date = calendar.date(byAdding: step.component, value: count * step.value, to: dueAt) else { break }
            if date > now { return date }
        }
        return dueAt
    }

    /// What this reminder becomes once it is done: a repeating one rolls to its next time and stays
    /// scheduled, others finish (the Mac scheduler's `afterFiring`).
    public func markedDone(at now: Date, calendar: Calendar = .current) -> Reminder {
        var next = self
        next.firedAt = now
        next.status = isRepeating ? .scheduled : .fired
        next.dueAt = nextDue(after: max(now, dueAt), calendar: calendar)
        return next
    }
}

// MARK: - Chats

public struct ChatRole: OpenStringEnum {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let user: ChatRole = "user"
    public static let assistant: ChatRole = "assistant"
}

public struct CitationKind: OpenStringEnum {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let document: CitationKind = "document"
    public static let fact: CitationKind = "fact"
    public static let history: CitationKind = "history"
    public static let note: CitationKind = "note"
    /// Phone addition: symptom logs, medications, doses and appointments.
    public static let journal: CitationKind = "journal"
}

public struct Citation: Codable, Hashable, Sendable, Identifiable {
    public var kind: CitationKind
    public var id: String
    public var title: String
    public var snippet: String

    public init(kind: CitationKind, id: String, title: String, snippet: String) {
        self.kind = kind
        self.id = id
        self.title = title
        self.snippet = snippet
    }
}

public struct ChatMessage: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var role: ChatRole
    public var content: String
    public var createdAt: Date
    public var citations: [Citation]

    public init(id: String = LeafyIds.make(), role: ChatRole, content: String, createdAt: Date = Date(),
                citations: [Citation] = []) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.citations = citations
    }
}

public struct ChatSession: LeafyRecord {
    public static let collection = SyncCollection.chats
    public static let defaultTitle = "New chat"
    public var id: String
    public var title: String
    public var createdAt: Date
    public var updatedAt: Date
    public var messages: [ChatMessage]

    public init(id: String = LeafyIds.make(), title: String = ChatSession.defaultTitle, createdAt: Date = Date(),
                updatedAt: Date? = nil, messages: [ChatMessage] = []) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.messages = messages
    }

    /// First words of the first question, ≤ 8 words / 60 chars (desktop auto-title rule).
    public static func autoTitle(from text: String) -> String {
        let words = text.split(whereSeparator: \.isWhitespace).prefix(8).joined(separator: " ")
        let clean = words.trimmingCharacters(in: CharacterSet(charactersIn: " ?.!,"))
        guard !clean.isEmpty else { return defaultTitle }
        return clean.count > 60 ? String(clean.prefix(59)) + "…" : clean
    }
}

// MARK: - History

public struct HistoryMode: OpenStringEnum {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let dictate: HistoryMode = "dictate"
    public static let ask: HistoryMode = "ask"
    public static let command: HistoryMode = "command"
}

public struct HistorySource: OpenStringEnum {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    /// Everything Leafy for iOS records uses this source (docs/SYNC.md §5).
    public static let phone: HistorySource = "phone"
}

public struct HistoryStatus: OpenStringEnum {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let ok: HistoryStatus = "ok"
    public static let empty: HistoryStatus = "empty"
    public static let error: HistoryStatus = "error"
    public static let cancelled: HistoryStatus = "cancelled"
}

public struct HistoryItem: LeafyRecord {
    public static let collection = SyncCollection.history
    public static let nullableKeys: Set<String> = ["app", "error", "audioPath"]

    public struct AppRef: Codable, Hashable, Sendable {
        public var name: String
        public var bundleId: String
        public init(name: String, bundleId: String) {
            self.name = name
            self.bundleId = bundleId
        }
    }

    public struct Timings: Codable, Hashable, Sendable {
        public var sttMs: Int?
        public var llmMs: Int?
        public var totalMs: Int?
        public init(sttMs: Int? = nil, llmMs: Int? = nil, totalMs: Int? = nil) {
            self.sttMs = sttMs
            self.llmMs = llmMs
            self.totalMs = totalMs
        }
        // Desktop declares these `number | null`, so nil is written as null.
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(sttMs, forKey: .sttMs)
            try container.encode(llmMs, forKey: .llmMs)
            try container.encode(totalMs, forKey: .totalMs)
        }
    }

    public struct Providers: Codable, Hashable, Sendable {
        public var stt: String?
        public var llm: String?
        public init(stt: String? = nil, llm: String? = nil) {
            self.stt = stt
            self.llm = llm
        }
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(stt, forKey: .stt)
            try container.encode(llm, forKey: .llm)
        }
    }

    public struct ActionSummary: Codable, Hashable, Sendable {
        public var tool: String
        public var title: String
        public var ok: Bool
        public init(tool: String, title: String, ok: Bool) {
            self.tool = tool
            self.title = title
            self.ok = ok
        }
    }

    public var id: String
    public var createdAt: Date
    public var mode: HistoryMode
    public var source: HistorySource
    public var status: HistoryStatus
    /// Speech-to-text output — the person's own words.
    public var raw: String
    /// Leafy's reply.
    public var output: String
    public var words: Int
    public var durationMs: Int
    public var app: AppRef?
    public var pasted: Bool
    public var error: String?
    public var timings: Timings
    public var providers: Providers
    public var actions: [ActionSummary]
    public var audioPath: String?

    public init(id: String = LeafyIds.make(), createdAt: Date = Date(), mode: HistoryMode = .command,
                source: HistorySource = .phone, status: HistoryStatus = .ok, raw: String, output: String,
                durationMs: Int = 0, error: String? = nil, timings: Timings = Timings(),
                providers: Providers = Providers(), actions: [ActionSummary] = []) {
        self.id = id
        self.createdAt = createdAt
        self.mode = mode
        self.source = source
        self.status = status
        self.raw = raw
        self.output = output
        self.words = raw.split(whereSeparator: \.isWhitespace).count
        self.durationMs = durationMs
        self.app = nil
        self.pasted = false
        self.error = error
        self.timings = timings
        self.providers = providers
        self.actions = actions
        self.audioPath = nil
    }
}
