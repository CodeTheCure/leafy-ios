import Foundation
import LeafyCore

/// A snapshot of the last two weeks for a care-team visit: symptoms, medications with adherence,
/// questions for the next appointment and recent visit notes. Plain values (Sendable) so the PDF can
/// be drawn off the main actor when it is shared.
struct VisitSummary: Hashable, Sendable {
    static let days = 14
    static let footer = "Made with Leafy by Code the Cure. Not medical advice."
    static let maxVisitNotes = 3
    static let maxVisitNoteLength = 1_500

    struct SymptomLine: Hashable, Sendable {
        var name: String
        var count: Int
        var average: Double
        var highest: Int
        var notes: [NoteLine]
    }

    struct NoteLine: Hashable, Sendable {
        var date: Date
        var text: String
    }

    struct MedicationLine: Hashable, Sendable {
        var name: String
        var schedule: String
        var instructions: String
        var refillNote: String?
        var isActive: Bool
        var taken: Int
        var skipped: Int
        var notLogged: Int
        var extra: Int

        var counted: Int { taken + skipped + notLogged }
        var percent: Int? { counted == 0 ? nil : Int((Double(taken) / Double(counted) * 100).rounded()) }
    }

    struct AppointmentLine: Hashable, Sendable {
        var title: String
        var provider: String
        var location: String
        var startsAt: Date
        var questions: [String]
    }

    struct VisitNote: Hashable, Sendable {
        var title: String
        var provider: String
        var date: Date
        var notes: String
    }

    var name: String
    var from: Date
    var to: Date
    var symptoms: [SymptomLine]
    var medications: [MedicationLine]
    var nextAppointment: AppointmentLine?
    var visitNotes: [VisitNote]

    // MARK: - Building

    /// Builds the summary for the `days` days ending at `now`. `focus` picks whose questions to
    /// include (default: the next upcoming appointment).
    static func make(name: String, medications: [Medication], doseLogs: [DoseLog], symptoms: [SymptomLog],
                     appointments: [Appointment], now: Date, focus: Appointment? = nil, days: Int = VisitSummary.days,
                     calendar: Calendar = .current) -> VisitSummary {
        let range = SymptomInsights.window(days: days, now: now, calendar: calendar)
        let symptomLines = SymptomInsights.summaries(SymptomInsights.logs(symptoms, in: range)).map { summary in
            SymptomLine(name: summary.name, count: summary.count, average: summary.average, highest: summary.highest,
                        notes: summary.notes.map { NoteLine(date: $0.date, text: $0.text) })
        }

        let medicationLines = medications
            .sorted { ($0.active ? 0 : 1, $0.name.lowercased()) < ($1.active ? 0 : 1, $1.name.lowercased()) }
            .compactMap { medication -> MedicationLine? in
                let counts = MedicationInsights.counts(for: medication, logs: doseLogs, range: range, now: now,
                                                       calendar: calendar)
                // A stopped medicine is listed only when these two weeks have something to say about it.
                guard medication.active || counts.counted + counts.extra > 0 else { return nil }
                let refill = medication.refillNote?.trimmingCharacters(in: .whitespacesAndNewlines)
                return MedicationLine(name: medication.displayName,
                                      schedule: MedicationWording.schedule(medication.schedule, calendar: calendar),
                                      instructions: medication.instructions.trimmingCharacters(in: .whitespacesAndNewlines),
                                      refillNote: (refill?.isEmpty ?? true) ? nil : refill,
                                      isActive: medication.active,
                                      taken: counts.taken, skipped: counts.skipped, notLogged: counts.notLogged,
                                      extra: counts.extra)
            }

        let upcoming = appointments
            .filter { ($0.endsAt ?? $0.startsAt.addingTimeInterval(3600)) >= now }
            .min { $0.startsAt < $1.startsAt }
        let target = focus ?? upcoming
        let appointmentLine = target.map { appointment in
            AppointmentLine(title: appointment.title, provider: appointment.provider, location: appointment.location,
                            startsAt: appointment.startsAt,
                            questions: appointment.questions
                                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                .filter { !$0.isEmpty })
        }

        let visitNotes = appointments
            .filter { $0.startsAt <= now && $0.startsAt >= range.lowerBound }
            .filter { !$0.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.startsAt > $1.startsAt }
            .prefix(maxVisitNotes)
            .map { VisitNote(title: $0.title, provider: $0.provider, date: $0.startsAt, notes: clipNotes($0.notes)) }

        return VisitSummary(name: name.trimmingCharacters(in: .whitespacesAndNewlines), from: range.lowerBound, to: now,
                            symptoms: symptomLines, medications: medicationLines, nextAppointment: appointmentLine,
                            visitNotes: Array(visitNotes))
    }

    private static func clipNotes(_ notes: String) -> String {
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxVisitNoteLength else { return trimmed }
        return String(trimmed.prefix(maxVisitNoteLength - 1)) + "…"
    }

    // MARK: - Words

    var title: String { name.isEmpty ? "Visit summary" : "Visit summary for \(name)" }

    /// "13 Nov – 26 Nov 2026 (last 14 days)"
    var rangeText: String {
        let start = from.formatted(.dateTime.day().month(.abbreviated))
        let end = to.formatted(.dateTime.day().month(.abbreviated).year())
        return "\(start) – \(end) (last \(VisitSummary.days) days)"
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }

    static func shortDate(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated))
    }

    /// "Logged 7 times. Average 4.6 of 10, highest 7 (Severe)."
    static func symptomDetail(_ line: SymptomLine) -> String {
        let times = line.count == 1 ? "once" : "\(line.count) times"
        return "Logged \(times). Average \(number(line.average)) of 10, highest \(line.highest) (\(Severity.word(for: line.highest)))."
    }

    /// "Taken 12 of 27 scheduled doses (44%). 1 skipped. 14 not logged."
    static func adherenceDetail(_ line: MedicationLine) -> String {
        var parts: [String] = []
        if let percent = line.percent {
            parts.append("Taken \(line.taken) of \(line.counted) scheduled doses (\(percent)%).")
            if line.skipped > 0 { parts.append("\(line.skipped) skipped.") }
            if line.notLogged > 0 { parts.append("\(line.notLogged) not logged.") }
        } else {
            parts.append("No scheduled doses in these two weeks.")
        }
        if line.extra > 0 { parts.append("Taken \(line.extra == 1 ? "once" : "\(line.extra) times") when needed.") }
        return parts.joined(separator: " ")
    }

    static func appointmentHeading(_ line: AppointmentLine) -> String {
        let when = line.startsAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
        let who = line.provider.isEmpty ? "" : ", \(line.provider)"
        return "\(line.title) (\(when)\(who))"
    }

    /// Plain-text version (also the share-sheet message).
    var plainText: String {
        var lines: [String] = [title, rangeText, ""]

        lines.append("Symptoms")
        if symptoms.isEmpty {
            lines.append("No symptoms logged in these two weeks.")
        }
        for symptom in symptoms {
            lines.append("- \(symptom.name): \(VisitSummary.symptomDetail(symptom))")
            for note in symptom.notes {
                lines.append("  \(VisitSummary.shortDate(note.date)): \"\(note.text)\"")
            }
        }
        lines.append("")

        lines.append("Medications")
        if medications.isEmpty {
            lines.append("No medications added.")
        }
        for medication in medications {
            let status = medication.isActive ? "" : " (stopped)"
            lines.append("- \(medication.name)\(status): \(medication.schedule).")
            lines.append("  \(VisitSummary.adherenceDetail(medication))")
            if !medication.instructions.isEmpty { lines.append("  \(medication.instructions)") }
            if let refill = medication.refillNote { lines.append("  \(refill)") }
        }
        lines.append("")

        if let appointment = nextAppointment {
            lines.append("Questions for \(VisitSummary.appointmentHeading(appointment))")
            if appointment.questions.isEmpty {
                lines.append("No questions added yet.")
            }
            for (index, question) in appointment.questions.enumerated() {
                lines.append("\(index + 1). \(question)")
            }
        } else {
            lines.append("Questions for the next appointment")
            lines.append("No upcoming appointment.")
        }

        if !visitNotes.isEmpty {
            lines.append("")
            lines.append("Notes from recent visits")
            for note in visitNotes {
                lines.append("- \(VisitSummary.shortDate(note.date)), \(note.title): \(note.notes)")
            }
        }

        lines.append("")
        lines.append(VisitSummary.footer)
        return lines.joined(separator: "\n")
    }

    /// "Leafy visit summary 2026-11-26.pdf"
    var fileName: String { "Leafy visit summary \(LeafyDates.day(to)).pdf" }
}
