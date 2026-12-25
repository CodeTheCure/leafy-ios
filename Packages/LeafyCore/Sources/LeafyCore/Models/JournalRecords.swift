import Foundation

// Health journal shapes (docs/SYNC.md §5).

// MARK: - Medications

/// `'daily' | number[]` — weekdays use 0 = Sunday … 6 = Saturday.
public enum ScheduleDays: Codable, Hashable, Sendable {
    case daily
    case weekdays([Int])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) {
            guard text == "daily" else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown schedule days: \(text)")
            }
            self = .daily
            return
        }
        let days = try container.decode([Int].self).filter { (0...6).contains($0) }
        self = .weekdays(Array(Set(days)).sorted())
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .daily: try container.encode("daily")
        case .weekdays(let days): try container.encode(days)
        }
    }

    /// Whether a dose is due on this weekday (0 = Sunday).
    public func includes(weekday: Int) -> Bool {
        switch self {
        case .daily: return true
        case .weekdays(let days): return days.contains(weekday)
        }
    }

    public var summary: String {
        switch self {
        case .daily: return "Every day"
        case .weekdays(let days):
            if days.isEmpty { return "No days chosen" }
            if days == [1, 2, 3, 4, 5] { return "Weekdays" }
            if days == [0, 6] { return "Weekends" }
            let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
            return days.map { names[$0] }.joined(separator: ", ")
        }
    }
}

public struct MedicationSchedule: Codable, Hashable, Sendable {
    /// Local clock times, `"08:00"`.
    public var times: [String]
    public var days: ScheduleDays

    public init(times: [String], days: ScheduleDays = .daily) {
        self.times = times
        self.days = days
    }
}

public struct Medication: LeafyRecord {
    public static let collection = SyncCollection.medications
    public static let nullableKeys: Set<String> = ["startedOn"]
    public static let optionalKeys: Set<String> = ["form", "refillNote"]
    public var id: String
    public var name: String
    /// e.g. "500 mg".
    public var dose: String
    /// e.g. "tablet". Optional on the wire.
    public var form: String?
    public var schedule: MedicationSchedule
    public var instructions: String
    public var active: Bool
    /// `YYYY-MM-DD` or nil.
    public var startedOn: String?
    public var createdAt: Date
    public var updatedAt: Date
    /// Phone addition (kept by other clients as an unknown field): "Refill on the 12th".
    public var refillNote: String?

    public init(id: String = LeafyIds.make(), name: String, dose: String, form: String? = nil,
                schedule: MedicationSchedule, instructions: String = "", active: Bool = true,
                startedOn: String? = nil, createdAt: Date = Date(), updatedAt: Date? = nil, refillNote: String? = nil) {
        self.id = id
        self.name = name
        self.dose = dose
        self.form = form
        self.schedule = schedule
        self.instructions = instructions
        self.active = active
        self.startedOn = startedOn
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.refillNote = refillNote
    }

    /// "Ondansetron 8 mg tablet"
    public var displayName: String {
        [name, dose, form ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

// MARK: - Dose logs

public struct DoseStatus: OpenStringEnum {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let taken: DoseStatus = "taken"
    public static let skipped: DoseStatus = "skipped"
}

public struct DoseLog: LeafyRecord {
    public static let collection = SyncCollection.doseLogs
    public static let nullableKeys: Set<String> = ["scheduledFor", "takenAt"]
    public var id: String
    public var medicationId: String
    public var scheduledFor: Date?
    public var takenAt: Date?
    public var status: DoseStatus
    public var note: String
    public var createdAt: Date

    public init(id: String = LeafyIds.make(), medicationId: String, scheduledFor: Date?, takenAt: Date?,
                status: DoseStatus = .taken, note: String = "", createdAt: Date = Date()) {
        self.id = id
        self.medicationId = medicationId
        self.scheduledFor = scheduledFor
        self.takenAt = takenAt
        self.status = status
        self.note = note
        self.createdAt = createdAt
    }
}

// MARK: - Symptoms

public struct SymptomSource: OpenStringEnum {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let voice: SymptomSource = "voice"
    public static let manual: SymptomSource = "manual"
    public static let agent: SymptomSource = "agent"
}

public struct SymptomLog: LeafyRecord {
    public static let collection = SyncCollection.symptomLogs
    public var id: String
    public var symptom: String
    /// 0–10.
    public var severity: Int
    public var notes: String
    public var occurredAt: Date
    public var source: SymptomSource
    public var createdAt: Date

    public init(id: String = LeafyIds.make(), symptom: String, severity: Int, notes: String = "",
                occurredAt: Date = Date(), source: SymptomSource = .manual, createdAt: Date = Date()) {
        self.id = id
        self.symptom = symptom
        self.severity = Severity.clamp(severity)
        self.notes = notes
        self.occurredAt = occurredAt
        self.source = source
        self.createdAt = createdAt
    }

    /// The Mac allows a fraction such as 6.5; the phone rounds it.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let severity = try values.decode(Double.self, forKey: .severity)
        guard severity.isFinite else {
            throw DecodingError.dataCorruptedError(forKey: .severity, in: values, debugDescription: "Not a number")
        }
        id = try values.decode(String.self, forKey: .id)
        symptom = try values.decode(String.self, forKey: .symptom)
        self.severity = Int(min(max(severity.rounded(), 0), 10))
        notes = try values.decode(String.self, forKey: .notes)
        occurredAt = try values.decode(Date.self, forKey: .occurredAt)
        source = try values.decode(SymptomSource.self, forKey: .source)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
    }
}

/// Plain words for a 0–10 severity, shared by the slider, the chart and Leafy's replies.
public enum Severity {
    public static let range = 0...10

    public static func clamp(_ value: Int) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    public static func word(for value: Int) -> String {
        switch clamp(value) {
        case 0: return "None"
        case 1...3: return "Mild"
        case 4...6: return "Moderate"
        case 7...9: return "Severe"
        default: return "Worst possible"
        }
    }

    /// "mild", "moderate"… as spoken words → a number (used when no number was said).
    public static func value(fromWord word: String) -> Int? {
        switch word.lowercased() {
        case "none", "no": return 0
        case "very mild", "slight", "a little", "little": return 2
        case "mild", "light": return 3
        case "moderate", "medium", "some", "okay": return 5
        case "bad", "pretty bad", "strong": return 7
        case "severe", "really bad", "very bad", "terrible", "awful": return 8
        case "worst", "unbearable", "worst possible", "excruciating": return 10
        default: return nil
        }
    }
}

// MARK: - Appointments

public struct Appointment: LeafyRecord {
    public static let collection = SyncCollection.appointments
    public static let nullableKeys: Set<String> = ["endsAt"]
    public var id: String
    public var title: String
    public var provider: String
    public var location: String
    public var startsAt: Date
    public var endsAt: Date?
    public var questions: [String]
    public var notes: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: String = LeafyIds.make(), title: String, provider: String = "", location: String = "",
                startsAt: Date, endsAt: Date? = nil, questions: [String] = [], notes: String = "",
                createdAt: Date = Date(), updatedAt: Date? = nil) {
        self.id = id
        self.title = title
        self.provider = provider
        self.location = location
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.questions = questions
        self.notes = notes
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }
}
