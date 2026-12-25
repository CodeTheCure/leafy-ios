import LeafyCore
import SwiftUI

/// Journal → Medications: today's doses, the adherence week, active and stopped medicines.
struct MedicationsSection: View {
    var now: Date
    @Binding var undo: MedicationUndo?

    @Environment(LeafyStore.self) private var store
    @State private var isAdding = false

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.xl) {
            if store.medications.isEmpty {
                EmptyStateView(pose: "holding-flower",
                               message: "Add the medicines you take. Leafy will remind you and keep track, so you don't have to remember.",
                               actionTitle: "Add your first medication") { isAdding = true }
            } else {
                todaysDoses
                MedicationAdherenceWeek(days: Adherence.week(ending: now, medications: store.medications,
                                                             logs: store.doseLogs, now: now))
                medicationList(title: "Your medicines", items: store.activeMedications)
                let stopped = store.medications.filter { !$0.active }
                if !stopped.isEmpty {
                    medicationList(title: "Not taking now", items: stopped)
                }
                Button {
                    isAdding = true
                } label: {
                    Label("Add a medication", systemImage: "plus")
                }
                .buttonStyle(.leafyPrimary)
            }
        }
        .sheet(isPresented: $isAdding) {
            MedicationEditor(medication: nil).leafySheetRoot()
        }
    }

    @ViewBuilder private var todaysDoses: some View {
        let doses = store.doses(on: now, now: now)
        LeafyCard {
            SectionHeader(title: "Today's doses", subtitle: dosesSubtitle(doses))
            if doses.isEmpty {
                Text("No doses scheduled today.")
                    .font(.lfCallout)
                    .foregroundStyle(Color.lfInkMuted)
            } else {
                VStack(spacing: 0) {
                    ForEach(doses) { dose in
                        MedicationDoseRow(dose: dose, now: now,
                                          takenAt: dose.logId.flatMap { id in store.doseLogs.first { $0.id == id }?.takenAt },
                                          onLog: { status in undo = MedicationDoseActions.log(dose, status: status, store: store) },
                                          onUndoLog: dose.logId.map { id in { store.delete(DoseLog.self, id: id) } })
                        if dose.id != doses.last?.id {
                            Divider().overlay(Color.lfHairline)
                        }
                    }
                }
            }
        }
    }

    private func dosesSubtitle(_ doses: [ScheduledDose]) -> String? {
        guard !doses.isEmpty else { return nil }
        let done = doses.filter { $0.state == .taken || $0.state == .skipped }.count
        return "\(done) of \(doses.count) logged"
    }

    private func medicationList(title: String, items: [Medication]) -> some View {
        VStack(alignment: .leading, spacing: LeafySpacing.s) {
            SectionHeader(title: title)
            if items.isEmpty {
                Text("None right now.")
                    .font(.lfCallout)
                    .foregroundStyle(Color.lfInkMuted)
            } else {
                VStack(spacing: 0) {
                    ForEach(items) { medication in
                        NavigationLink(value: JournalRoute.medication(medication.id)) {
                            MedicationRow(medication: medication)
                        }
                        .buttonStyle(.plain)
                        if medication.id != items.last?.id {
                            Divider().overlay(Color.lfHairline).padding(.leading, LeafySpacing.l)
                        }
                    }
                }
                .background(Color.lfSurface1, in: RoundedRectangle(cornerRadius: LeafyRadius.card, style: .continuous))
            }
        }
    }
}

/// Name, dose, schedule and refill note. Used in lists.
struct MedicationRow: View {
    var medication: Medication

    var body: some View {
        HStack(spacing: LeafySpacing.m) {
            IconChip(systemName: medication.active ? "pills" : "pause.circle",
                     tint: medication.active ? .lfAccent : .lfInkFaint, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(medication.displayName)
                    .font(.lfBody.weight(.medium))
                    .foregroundStyle(medication.active ? Color.lfInk : Color.lfInkMuted)
                Text(MedicationWording.schedule(medication.schedule))
                    .font(.footnote)
                    .foregroundStyle(Color.lfInkMuted)
                if let refill = medication.refillNote, !refill.isEmpty {
                    Label(refill, systemImage: "arrow.clockwise")
                        .font(.footnote)
                        .foregroundStyle(Color.lfInkFaint)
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
        .accessibilityHint("Opens details and dose history")
    }
}

/// Seven day columns: a shape and a number for each day (never colour alone).
struct MedicationAdherenceWeek: View {
    var days: [DayAdherence]

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        LeafyCard {
            SectionHeader(title: "Last 7 days", subtitle: overallText)
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: LeafySpacing.s) {
                    ForEach(days) { day in
                        HStack(spacing: LeafySpacing.m) {
                            MedicationAdherenceMark(day: day)
                            Text(MedicationInsights.adherenceLabel(day))
                                .font(.lfCallout)
                                .foregroundStyle(Color.lfInk)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(MedicationInsights.adherenceLabel(day))
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(days) { day in
                        VStack(spacing: LeafySpacing.xs + 2) {
                            Text(day.day.formatted(.dateTime.weekday(.narrow)))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Calendar.current.isDateInToday(day.day) ? Color.lfInk : Color.lfInkMuted)
                            MedicationAdherenceMark(day: day)
                            Text(day.scheduled > 0 ? "\(day.taken)/\(day.scheduled)" : "–")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Color.lfInkMuted)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(MedicationInsights.adherenceLabel(day))
                    }
                }
            }
            Text("Full circle: all taken. Half: some. Ring: none logged. Dash: nothing scheduled.")
                .font(.caption)
                .foregroundStyle(Color.lfInkFaint)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        }
    }

    private var overallText: String? {
        guard let ratio = Adherence.overall(days) else { return "No doses were scheduled" }
        return "\(Int((ratio * 100).rounded()))% of scheduled doses taken"
    }
}

/// Full / half / empty circle or a dash.
struct MedicationAdherenceMark: View {
    var day: DayAdherence

    var body: some View {
        ZStack {
            if day.scheduled == 0 {
                Capsule().fill(Color.lfInkGhost).frame(width: 14, height: 3)
            } else if day.taken >= day.scheduled {
                Circle().fill(Color.lfAccent)
                Image(systemName: "checkmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.lfAccentInk)
            } else if day.taken > 0 {
                Circle().strokeBorder(Color.lfAccent, lineWidth: 2)
                MedicationHalfCircle().fill(Color.lfAccent).padding(2)
            } else {
                Circle().strokeBorder(Color.lfInkFaint, lineWidth: 2)
            }
        }
        .frame(width: 28, height: 28)
        .leafyIconInCircle()
        .accessibilityHidden(true)
    }
}

/// The left half of a circle.
struct MedicationHalfCircle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        path.move(to: center)
        path.addArc(center: center, radius: min(rect.width, rect.height) / 2, startAngle: .degrees(90),
                    endAngle: .degrees(270), clockwise: false)
        path.closeSubpath()
        return path
    }
}
