import LeafyCore
import SwiftUI
import UIKit

/// Shows exactly what will be shared — the last two weeks — before the person shares it as a PDF.
struct VisitSummarySheet: View {
    /// Whose questions to include (default: the next appointment).
    var focus: Appointment?

    @Environment(LeafyStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let summary = VisitSummaryBuilder.summary(store: store, now: Date(), focus: focus)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: LeafySpacing.xl) {
                    header(summary)
                    symptoms(summary)
                    medications(summary)
                    questions(summary)
                    visitNotes(summary)
                    Text(VisitSummary.footer)
                        .font(.footnote)
                        .foregroundStyle(Color.lfInkFaint)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                }
                .padding(LeafySpacing.l)
            }
            .leafyScreenBackground()
            .navigationTitle("Visit summary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                actions(summary)
            }
        }
    }

    private func actions(_ summary: VisitSummary) -> some View {
        VStack(spacing: LeafySpacing.s) {
            ShareLink(item: VisitSummaryShareItem(summary: summary), subject: Text(summary.title),
                      message: Text(summary.plainText), preview: SharePreview(summary.title, image: Self.previewImage)) {
                Label("Share as PDF", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.leafyPrimary)
            .accessibilityHint("Choose who to send it to. Nothing is sent until you pick.")
            Button {
                PrivateClipboard.copy(summary.plainText)
                model.show("Summary copied. It stays on the clipboard for 10 minutes.", kind: .success)
            } label: {
                Label("Copy as text", systemImage: "doc.on.doc")
            }
            .buttonStyle(.leafyGhost)
        }
        .padding(.horizontal, LeafySpacing.l)
        .padding(.top, LeafySpacing.s)
        .padding(.bottom, LeafySpacing.s)
        .background(Color.lfBg.opacity(0.96))
    }

    static var previewImage: Image {
        if let image = LeafyRenderer.image(pose: "holding-heart", scale: 8) {
            return Image(uiImage: UIImage(cgImage: image))
        }
        return Image(systemName: "doc.richtext")
    }

    private func header(_ summary: VisitSummary) -> some View {
        HStack(alignment: .top, spacing: LeafySpacing.m) {
            VStack(alignment: .leading, spacing: LeafySpacing.xs) {
                Text(summary.title)
                    .font(.lfTitle)
                    .foregroundStyle(Color.lfInk)
                    .accessibilityAddTraits(.isHeader)
                Text(summary.rangeText)
                    .font(.lfCallout)
                    .foregroundStyle(Color.lfInkMuted)
                Text("Check it over. You choose who gets it.")
                    .font(.footnote)
                    .foregroundStyle(Color.lfInkFaint)
            }
            Spacer(minLength: 0)
            LeafyPixelImage(pose: "holding-heart", scale: 2)
        }
    }

    private func symptoms(_ summary: VisitSummary) -> some View {
        LeafyCard {
            SectionHeader(title: "Symptoms")
            if summary.symptoms.isEmpty {
                Text("No symptoms logged in these two weeks.").font(.lfCallout).foregroundStyle(Color.lfInkMuted)
            }
            ForEach(summary.symptoms, id: \.name) { line in
                VStack(alignment: .leading, spacing: LeafySpacing.xs) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(line.name).font(.lfBody.weight(.medium)).foregroundStyle(Color.lfInk)
                        Spacer(minLength: LeafySpacing.s)
                        SeverityBadge(severity: line.highest)
                            .accessibilityLabel("Highest \(line.highest) of 10, \(Severity.word(for: line.highest))")
                    }
                    Text(VisitSummary.symptomDetail(line))
                        .font(.footnote).foregroundStyle(Color.lfInkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(line.notes, id: \.self) { note in
                        Text("\(VisitSummary.shortDate(note.date)): “\(note.text)”")
                            .font(.footnote).foregroundStyle(Color.lfInkFaint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func medications(_ summary: VisitSummary) -> some View {
        LeafyCard {
            SectionHeader(title: "Medications")
            if summary.medications.isEmpty {
                Text("No medications added.").font(.lfCallout).foregroundStyle(Color.lfInkMuted)
            }
            ForEach(summary.medications, id: \.name) { line in
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.isActive ? line.name : "\(line.name) (stopped)")
                        .font(.lfBody.weight(.medium)).foregroundStyle(Color.lfInk)
                    Text(line.schedule).font(.footnote).foregroundStyle(Color.lfInkMuted)
                    Text(VisitSummary.adherenceDetail(line)).font(.footnote).foregroundStyle(Color.lfInkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    if let refill = line.refillNote {
                        Text(refill).font(.footnote).foregroundStyle(Color.lfInkFaint)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func questions(_ summary: VisitSummary) -> some View {
        LeafyCard {
            if let appointment = summary.nextAppointment {
                SectionHeader(title: "Questions to ask", subtitle: VisitSummary.appointmentHeading(appointment))
                if appointment.questions.isEmpty {
                    Text("No questions added yet.").font(.lfCallout).foregroundStyle(Color.lfInkMuted)
                }
                ForEach(Array(appointment.questions.enumerated()), id: \.offset) { index, question in
                    HStack(alignment: .firstTextBaseline, spacing: LeafySpacing.s) {
                        Text("\(index + 1).").font(.lfCallout.monospacedDigit()).foregroundStyle(Color.lfInkFaint)
                        Text(question).font(.lfCallout).foregroundStyle(Color.lfInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            } else {
                SectionHeader(title: "Questions to ask")
                Text("No upcoming appointment.").font(.lfCallout).foregroundStyle(Color.lfInkMuted)
            }
        }
    }

    @ViewBuilder private func visitNotes(_ summary: VisitSummary) -> some View {
        if !summary.visitNotes.isEmpty {
            LeafyCard {
                SectionHeader(title: "Notes from recent visits")
                ForEach(summary.visitNotes, id: \.self) { note in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(VisitSummary.shortDate(note.date)), \(note.title)")
                            .font(.lfCallout.weight(.medium)).foregroundStyle(Color.lfInk)
                        Text(note.notes).font(.footnote).foregroundStyle(Color.lfInkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

#Preview("Visit summary") {
    let store = LeafyStore(inMemory: true)
    SampleData.seed(store)
    return VisitSummarySheet()
        .environment(store)
        .environment(AppModel.shared)
        .environment(AppSettings.shared)
        .preferredColorScheme(.dark)
}
