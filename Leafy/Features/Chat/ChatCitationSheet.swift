import LeafyCore
import SwiftUI

/// Shows where a reply's information came from: the matching snippet and the saved item itself.
struct ChatCitationSheet: View {
    var citation: Citation

    @Environment(LeafyStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: LeafySpacing.l) {
                    header
                    if !citation.snippet.isEmpty {
                        LeafyCard(tone: .lfAccentSoft) {
                            Text("The part Leafy used")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.lfInkMuted)
                            Text(citation.snippet)
                                .font(.lfBody)
                                .foregroundStyle(Color.lfInk)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    source
                }
                .padding(LeafySpacing.l)
            }
            .leafyScreenBackground()
            .navigationTitle(ChatPrompt.kindLabel(citation.kind))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .frame(minHeight: LeafySpacing.target)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: LeafySpacing.m) {
            IconChip(systemName: ChatPrompt.kindIcon(citation.kind), tint: .lfAccent, size: 40)
            Text(citation.title)
                .font(.lfTitle)
                .foregroundStyle(Color.lfInk)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder
    private var source: some View {
        switch citation.kind {
        case .note:
            if let note = store.item(Note.self, id: citation.id) {
                sourceCard(title: "Note", date: note.updatedAt, body: note.body)
            } else { missing }
        case .fact:
            if let fact = store.item(Fact.self, id: citation.id) {
                sourceCard(title: "\(fact.category.label) · \(fact.label)", date: fact.updatedAt, body: fact.value)
            } else { missing }
        case .document:
            if let document = store.item(LeafyDocument.self, id: citation.id) {
                sourceCard(title: "Document", date: document.createdAt, body: ChatCitationSheet.excerpt(document.text))
            } else { missing }
        case .history:
            if let item = store.item(HistoryItem.self, id: citation.id) {
                let body = item.output.isEmpty ? item.raw : "You: \(item.raw)\n\nLeafy: \(item.output)"
                sourceCard(title: "Something you said", date: item.createdAt, body: body)
            } else { missing }
        default:
            journalSource
        }
    }

    @ViewBuilder
    private var journalSource: some View {
        if let log = store.item(SymptomLog.self, id: citation.id) {
            let notes = log.notes.isEmpty ? "" : "\n\n\(log.notes)"
            sourceCard(title: "Symptom", date: log.occurredAt,
                       body: "\(log.symptom), \(log.severity) out of 10 (\(Severity.word(for: log.severity).lowercased())).\(notes)")
        } else if let med = store.item(Medication.self, id: citation.id) {
            let instructions = med.instructions.isEmpty ? "" : "\n\n\(med.instructions)"
            sourceCard(title: "Medication", date: med.updatedAt,
                       body: "\(med.displayName)\n\(med.schedule.days.summary) at \(med.schedule.times.joined(separator: ", ")).\(instructions)")
        } else if let appointment = store.item(Appointment.self, id: citation.id) {
            let questions = appointment.questions.isEmpty ? "" : "\n\nQuestions to ask:\n" + appointment.questions.map { "• \($0)" }.joined(separator: "\n")
            let place = [appointment.provider, appointment.location].filter { !$0.isEmpty }.joined(separator: " · ")
            sourceCard(title: "Appointment", date: appointment.startsAt,
                       body: "\(appointment.title)\(place.isEmpty ? "" : "\n\(place)")\(questions)")
        } else {
            missing
        }
    }

    private func sourceCard(title: String, date: Date, body: String) -> some View {
        LeafyCard {
            HStack {
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Color.lfInkMuted)
                Spacer()
                Text(date, format: .dateTime.day().month(.abbreviated).year())
                    .font(.footnote)
                    .foregroundStyle(Color.lfInkFaint)
            }
            Text(body.isEmpty ? "No text." : body)
                .font(.lfBody)
                .foregroundStyle(Color.lfInk)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var missing: some View {
        LeafyCard {
            Text("This item is no longer on this iPhone. It may have been deleted.")
                .font(.lfBody)
                .foregroundStyle(Color.lfInkMuted)
        }
    }

    /// Long documents: show the first part here; the full text lives in Notes → Memory → Documents.
    static let excerptChars = 4_000

    static func excerpt(_ text: String) -> String {
        guard text.count > excerptChars else { return text }
        return String(text.prefix(excerptChars)) + "…\n\n(Open Notes → Memory → Documents to read all of it.)"
    }
}

#Preview {
    ChatCitationSheet(citation: Citation(kind: .note, id: "missing", title: "Questions for Dr. Rao",
                                         snippet: "Ask about the tingling in my fingers after cycle 3."))
        .notesPreviewEnvironment()
}
