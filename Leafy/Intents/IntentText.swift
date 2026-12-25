import Foundation
import LeafyAssistantKit
import LeafyCore

/// Plain-language checks and replies shared by the Siri intents. Pure, so they're unit-tested.
enum IntentUrgency {
    /// The same urgent-wording detector the assistant uses. Not a diagnosis.
    static func warning(for text: String) -> EmergencyAdvice? {
        EmergencyAdvice.check(text, regionCode: Locale.current.region?.identifier)
    }

    /// "Logged headache, 6 out of 10.", led by the urgent line when there is one.
    static func logDialog(symptom: String, severity: Int?, warning: String?) -> String {
        let name = symptom.lowercased()
        let logged = severity.map { "Logged \(name), \($0) out of 10." }
            ?? "Logged \(name). You can set how strong it is in your journal."
        return warning.map { "\($0) \(logged)" } ?? logged
    }

    /// Splits a leading severity word off the symptom ("bad headache" → ("headache", 7)).
    static func severity(fromSymptom text: String) -> (symptom: String, severity: Int?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let words = ["worst possible", "really bad", "very bad", "pretty bad", "very mild", "a little", "slight",
                     "mild", "light", "moderate", "medium", "bad", "strong", "severe", "terrible", "awful",
                     "worst", "unbearable", "excruciating"]
        for word in words where lower.hasPrefix(word + " ") {
            let rest = String(trimmed.dropFirst(word.count)).trimmingCharacters(in: .whitespaces)
            return (rest, Severity.value(fromWord: word))
        }
        return (trimmed, nil)
    }
}

/// Spoken summaries for "What's next".
enum IntentSummary {
    static func whatsNext(medications: [Medication], logs: [DoseLog], reminders: [Reminder],
                          appointments: [Appointment], now: Date, calendar: Calendar = .current) -> String {
        var parts: [String] = []
        if let dose = DoseSchedule.next(from: now, medications: medications, logs: logs, calendar: calendar) {
            let name = [dose.medicationName, dose.dose].filter { !$0.isEmpty }.joined(separator: " ")
            if dose.state == .due && dose.scheduledFor <= now {
                parts.append("\(name) was due at \(when(dose.scheduledFor, now: now, calendar: calendar)).")
            } else {
                parts.append("Next dose: \(name) at \(when(dose.scheduledFor, now: now, calendar: calendar)).")
            }
        }
        let nextReminder = reminders.filter(\.isPending)
            .map { ($0, $0.nextDue(after: now, calendar: calendar)) }
            .filter { $0.1 >= now }
            .min { $0.1 < $1.1 }
        if let next = nextReminder {
            let label = next.0.kind == .timer ? "Timer" : "Reminder"
            parts.append("\(label): \(next.0.text) at \(when(next.1, now: now, calendar: calendar)).")
        }
        if let appointment = appointments
            .filter({ ($0.endsAt ?? $0.startsAt.addingTimeInterval(3600)) >= now })
            .min(by: { $0.startsAt < $1.startsAt }) {
            parts.append("Appointment: \(appointment.title) \(day(appointment.startsAt, now: now, calendar: calendar)).")
        }
        return parts.isEmpty ? "Nothing is scheduled right now." : parts.joined(separator: " ")
    }

    /// "8:00 PM", "tomorrow at 8:00 PM" or "Friday at 8:00 PM".
    static func when(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "tomorrow at \(time)"
        }
        return "\(date.formatted(.dateTime.weekday(.wide))) at \(time)"
    }

    /// "today at 10:30 AM", "tomorrow at 10:30 AM", "on Friday at 10:30 AM", "on March 3 at 10:30 AM".
    static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return "today at \(time)" }
        let phrase = when(date, now: now, calendar: calendar)
        if phrase.hasPrefix("tomorrow") { return phrase }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        if days < 7 { return "on \(phrase)" }
        return "on \(date.formatted(.dateTime.month(.wide).day())) at \(time)"
    }
}
