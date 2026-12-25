import Foundation
import LeafyCore

// Pure symptom aggregation shared by the Journal trend chart, Today and the visit summary.
// No SwiftUI here so every rule is unit-tested (LeafyTests/JournalTests.swift).

/// The symptoms offered as one-tap chips when logging.
enum SymptomCatalog {
    static let common = [
        "Fatigue", "Nausea", "Pain", "Headache", "Tingling", "Brain fog", "Sleep trouble", "Low mood",
        "Appetite", "Mouth sores", "Diarrhea", "Constipation", "Shortness of breath", "Fever",
    ]

    /// Case- and space-insensitive grouping key ("brain  Fog" == "Brain fog").
    static func key(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    /// Sentence-case display name with tidy spacing.
    static func displayName(_ name: String) -> String {
        let tidy = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let first = tidy.first else { return "" }
        return first.uppercased() + tidy.dropFirst()
    }

    /// Chips to show: the person's own recent symptoms that aren't in the common list come first.
    static func chips(recent logs: [SymptomLog], limit: Int = 4) -> [String] {
        let commonKeys = Set(common.map(key))
        var seen = Set<String>()
        var personal: [String] = []
        for log in logs.sorted(by: { $0.occurredAt > $1.occurredAt }) {
            let k = key(log.symptom)
            guard !k.isEmpty, !commonKeys.contains(k), !seen.contains(k) else { continue }
            seen.insert(k)
            personal.append(displayName(log.symptom))
            if personal.count == limit { break }
        }
        return personal + common
    }
}

/// When to show the calm "call your care team" card. It never blocks saving.
enum SymptomSafety {
    static let severeThreshold = 8
    static let message = "If this feels severe or sudden, call your care team now or emergency services."

    private static let urgentPhrases = [
        "fever", "temperature", "chills", "shortness of breath", "short of breath", "breathless",
        "trouble breathing", "can't breathe", "cannot breathe", "hard to breathe", "chest pain",
        "chest tightness", "chest pressure",
    ]

    static func shouldNudge(symptom: String, severity: Int) -> Bool {
        if severity >= severeThreshold { return true }
        let text = SymptomCatalog.key(symptom).replacingOccurrences(of: "’", with: "'")
        return urgentPhrases.contains { text.contains($0) }
    }
}

/// One point of a trend: the highest severity logged for one symptom on one day.
struct SymptomTrendPoint: Hashable, Identifiable {
    var symptom: String
    var day: Date
    var severity: Int
    /// How many logs that day.
    var count: Int

    var id: String { "\(SymptomCatalog.key(symptom))|\(Int(day.timeIntervalSince1970))" }
}

/// Count, average and highest severity for one symptom over a period, plus notable notes.
struct SymptomSummary: Hashable, Identifiable {
    struct NoteLine: Hashable {
        var date: Date
        var text: String
        var severity: Int
    }

    var name: String
    var count: Int
    var average: Double
    var highest: Int
    var latest: Date
    var notes: [NoteLine]

    var id: String { SymptomCatalog.key(name) }
}

struct SymptomDay: Hashable, Identifiable {
    var day: Date
    var logs: [SymptomLog]
    var id: Date { day }
}

enum SymptomInsights {
    static let maxNotesPerSymptom = 3
    static let maxNoteLength = 220

    /// Logs from the start of the day `days - 1` days before `now` through `now`.
    static func window(days: Int, now: Date, calendar: Calendar = .current) -> ClosedRange<Date> {
        let start = calendar.date(byAdding: .day, value: -(max(days, 1) - 1), to: calendar.startOfDay(for: now))
            ?? now.addingTimeInterval(-Double(days) * 86_400)
        return start...now
    }

    static func logs(_ logs: [SymptomLog], in range: ClosedRange<Date>) -> [SymptomLog] {
        logs.filter { range.contains($0.occurredAt) }
    }

    /// Per-symptom, per-day points (highest that day), oldest first.
    static func trend(logs: [SymptomLog], days: Int, now: Date, calendar: Calendar = .current) -> [SymptomTrendPoint] {
        let recent = self.logs(logs, in: window(days: days, now: now, calendar: calendar))
        let names = displayNames(recent)
        var buckets: [String: (max: Int, count: Int, day: Date, key: String)] = [:]
        for log in recent {
            let key = SymptomCatalog.key(log.symptom)
            guard !key.isEmpty else { continue }
            let day = calendar.startOfDay(for: log.occurredAt)
            let bucket = "\(key)|\(day.timeIntervalSince1970)"
            if let existing = buckets[bucket] {
                buckets[bucket] = (max(existing.max, log.severity), existing.count + 1, day, key)
            } else {
                buckets[bucket] = (log.severity, 1, day, key)
            }
        }
        return buckets.values
            .map { SymptomTrendPoint(symptom: names[$0.key] ?? SymptomCatalog.displayName($0.key), day: $0.day,
                                     severity: $0.max, count: $0.count) }
            .sorted { ($0.day, $0.symptom) < ($1.day, $1.symptom) }
    }

    /// Distinct symptoms in `logs`, most logged first (ties: most recent first).
    static func names(in logs: [SymptomLog]) -> [String] {
        summaries(logs).map(\.name)
    }

    /// One summary per symptom, most logged first, then highest severity, then most recent.
    static func summaries(_ logs: [SymptomLog]) -> [SymptomSummary] {
        let names = displayNames(logs)
        let groups = Dictionary(grouping: logs.filter { !SymptomCatalog.key($0.symptom).isEmpty }) {
            SymptomCatalog.key($0.symptom)
        }
        return groups.map { key, group in
            let total = group.reduce(0) { $0 + $1.severity }
            let notes = group
                .filter { !$0.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .sorted { ($0.severity, $0.occurredAt) > ($1.severity, $1.occurredAt) }
                .prefix(maxNotesPerSymptom)
                .map { SymptomSummary.NoteLine(date: $0.occurredAt, text: clip($0.notes), severity: $0.severity) }
                .sorted { $0.date < $1.date }
            return SymptomSummary(name: names[key] ?? SymptomCatalog.displayName(key), count: group.count,
                                  average: Double(total) / Double(group.count),
                                  highest: group.map(\.severity).max() ?? 0,
                                  latest: group.map(\.occurredAt).max() ?? .distantPast,
                                  notes: notes)
        }
        .sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            if lhs.highest != rhs.highest { return lhs.highest > rhs.highest }
            return lhs.latest > rhs.latest
        }
    }

    /// Logs grouped by local day, newest day first, newest log first within a day.
    static func days(_ logs: [SymptomLog], calendar: Calendar = .current) -> [SymptomDay] {
        Dictionary(grouping: logs) { calendar.startOfDay(for: $0.occurredAt) }
            .map { SymptomDay(day: $0.key, logs: $0.value.sorted { $0.occurredAt > $1.occurredAt }) }
            .sorted { $0.day > $1.day }
    }

    /// Highest severity logged in the last `hours` hours (Leafy's "that sounded hard" cue).
    static func recentHighest(_ logs: [SymptomLog], now: Date, hours: Double = 6) -> Int? {
        let since = now.addingTimeInterval(-hours * 3600)
        return logs.filter { $0.occurredAt >= since && $0.occurredAt <= now }.map(\.severity).max()
    }

    /// The display name for each key: the spelling used most recently.
    private static func displayNames(_ logs: [SymptomLog]) -> [String: String] {
        var names: [String: (String, Date)] = [:]
        for log in logs {
            let key = SymptomCatalog.key(log.symptom)
            guard !key.isEmpty else { continue }
            if let existing = names[key], existing.1 >= log.occurredAt { continue }
            names[key] = (SymptomCatalog.displayName(log.symptom), log.occurredAt)
        }
        return names.mapValues(\.0)
    }

    static func clip(_ text: String, limit: Int = maxNoteLength) -> String {
        let tidy = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard tidy.count > limit else { return tidy }
        return String(tidy.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
}
