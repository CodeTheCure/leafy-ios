import LeafyCore
import SwiftUI

/// Journal → Appointments: coming up and past, add, and the visit summary.
struct AppointmentsSection: View {
    var now: Date
    var onShowSummary: () -> Void

    @Environment(LeafyStore.self) private var store
    @State private var isAdding = false
    @State private var showsAllPast = false

    private static let pastPreview = 5

    var body: some View {
        let upcoming = store.appointments.filter { ($0.endsAt ?? $0.startsAt.addingTimeInterval(3600)) >= now }
        let past = store.appointments.filter { ($0.endsAt ?? $0.startsAt.addingTimeInterval(3600)) < now }
            .sorted { $0.startsAt > $1.startsAt }

        VStack(alignment: .leading, spacing: LeafySpacing.xl) {
            Button {
                isAdding = true
            } label: {
                Label("Add an appointment", systemImage: "plus")
            }
            .buttonStyle(.leafyPrimary)

            if store.appointments.isEmpty {
                EmptyStateView(pose: "writing-notes",
                               message: "Add your next visit. Leafy helps you gather questions so nothing gets forgotten.")
            } else {
                group(title: "Coming up", items: upcoming, emptyText: "Nothing booked. Add your next visit when you know it.")
                if !past.isEmpty {
                    group(title: "Past", items: showsAllPast ? past : Array(past.prefix(Self.pastPreview)), emptyText: "")
                    if past.count > Self.pastPreview && !showsAllPast {
                        Button("Show all past visits (\(past.count))") { showsAllPast = true }
                            .buttonStyle(.leafy(.ghost, fullWidth: false))
                            .frame(maxWidth: .infinity)
                    }
                }
            }

            LeafyCard {
                SectionHeader(title: "Visit summary",
                              subtitle: "Two weeks of symptoms and medicines, with your questions, as a PDF.")
                Button {
                    onShowSummary()
                } label: {
                    Label("Prepare a visit summary", systemImage: "doc.richtext")
                }
                .buttonStyle(.leafyGhost)
            }
        }
        .sheet(isPresented: $isAdding) {
            AppointmentEditor(appointment: nil).leafySheetRoot()
        }
    }

    private func group(title: String, items: [Appointment], emptyText: String) -> some View {
        VStack(alignment: .leading, spacing: LeafySpacing.s) {
            SectionHeader(title: title)
            if items.isEmpty {
                Text(emptyText).font(.lfCallout).foregroundStyle(Color.lfInkMuted)
            } else {
                VStack(spacing: 0) {
                    ForEach(items) { appointment in
                        NavigationLink(value: JournalRoute.appointment(appointment.id)) {
                            AppointmentRow(appointment: appointment, now: now)
                        }
                        .buttonStyle(.plain)
                        if appointment.id != items.last?.id {
                            Divider().overlay(Color.lfHairline).padding(.leading, LeafySpacing.l)
                        }
                    }
                }
                .background(Color.lfSurface1, in: RoundedRectangle(cornerRadius: LeafyRadius.card, style: .continuous))
            }
        }
    }
}

/// Title, when, who/where and how many questions are ready.
struct AppointmentRow: View {
    var appointment: Appointment
    var now: Date

    var body: some View {
        HStack(alignment: .top, spacing: LeafySpacing.m) {
            AppointmentDateBadge(date: appointment.startsAt)
            VStack(alignment: .leading, spacing: 2) {
                Text(appointment.title)
                    .font(.lfBody.weight(.medium))
                    .foregroundStyle(Color.lfInk)
                Text(TodayWording.when(appointment.startsAt, now: now))
                    .font(.footnote)
                    .foregroundStyle(Color.lfInkMuted)
                let place = [appointment.provider, appointment.location].filter { !$0.isEmpty }.joined(separator: " · ")
                if !place.isEmpty {
                    Text(place).font(.footnote).foregroundStyle(Color.lfInkMuted)
                }
                if !appointment.questions.isEmpty {
                    Label("\(appointment.questions.count) question\(appointment.questions.count == 1 ? "" : "s") ready",
                          systemImage: "questionmark.bubble")
                        .font(.footnote)
                        .foregroundStyle(Color.lfAccent)
                }
            }
            Spacer(minLength: LeafySpacing.s)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.lfInkFaint)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, LeafySpacing.l)
        .padding(.vertical, LeafySpacing.m)
        .frame(minHeight: LeafySpacing.target)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens questions and notes")
    }
}

/// A small calendar-page badge: month over day number.
struct AppointmentDateBadge: View {
    var date: Date

    var body: some View {
        VStack(spacing: 0) {
            Text(date.formatted(.dateTime.month(.abbreviated)))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.lfAccent)
                .textCase(.uppercase)
            Text(date.formatted(.dateTime.day()))
                .font(.lfHeadline.monospacedDigit())
                .foregroundStyle(Color.lfInk)
        }
        .frame(minWidth: 44, minHeight: 44)
        .background(Color.lfGhost, in: RoundedRectangle(cornerRadius: LeafyRadius.chip, style: .continuous))
        .accessibilityHidden(true)
    }
}
