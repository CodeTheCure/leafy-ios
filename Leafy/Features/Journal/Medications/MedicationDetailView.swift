import LeafyCore
import SwiftUI

/// One medication: what and when, a "Log a dose now" action, two weeks of dose history, edit, delete.
struct MedicationDetailView: View {
    var medicationId: String

    @Environment(LeafyStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    @State private var undo: MedicationUndo?
    @State private var logCount = 0

    private var medication: Medication? { store.item(Medication.self, id: medicationId) }

    var body: some View {
        TimelineView(.everyMinute) { context in
            if let medication {
                content(medication, now: context.date)
            } else {
                EmptyStateView(pose: "confused", message: "This medication was deleted.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .leafyScreenBackground()
            }
        }
        .navigationTitle(medication?.name ?? "Medication")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            TalkToLeafyToolbarItem()
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") { isEditing = true }
                    .disabled(medication == nil)
            }
        }
        .sheet(isPresented: $isEditing) {
            MedicationEditor(medication: medication).leafySheetRoot()
        }
        .safeAreaInset(edge: .bottom) {
            if let undo {
                MedicationUndoBanner(undo: undo, onUndo: {
                    self.undo = MedicationDoseActions.undo(undo, store: store)
                }, onDismiss: { self.undo = nil })
            }
        }
        .leafyHaptic(logCount)
        .onChange(of: undo) { _, newValue in if newValue != nil { logCount += 1 } }
        .confirmationDialog("Delete \(medication?.name ?? "this medication")?", isPresented: $isConfirmingDelete,
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let medication, store.delete(medication) else { return }
                model.show("\(medication.name) deleted.", kind: .info)
                dismiss()
            }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text("Reminders for it stop. To keep its history, turn off “Taking this now” instead.")
        }
    }

    private func content(_ medication: Medication, now: Date) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LeafySpacing.xl) {
                header(medication)
                Button {
                    undo = MedicationDoseActions.logNow(medication, store: store, now: Date())
                } label: {
                    Label("Log a dose now", systemImage: "checkmark")
                }
                .buttonStyle(.leafyPrimary)
                .accessibilityHint("Records that you took \(medication.name) just now")

                history(medication, now: now)

                Button("Delete medication", role: .destructive) { isConfirmingDelete = true }
                    .buttonStyle(.leafyDanger)
            }
            .padding(LeafySpacing.l)
        }
        .leafyScreenBackground()
    }

    private func header(_ medication: Medication) -> some View {
        LeafyCard {
            VStack(alignment: .leading, spacing: LeafySpacing.xs) {
                Text(medication.displayName)
                    .font(.lfTitle)
                    .foregroundStyle(Color.lfInk)
                    .accessibilityAddTraits(.isHeader)
                if !medication.active {
                    Text("Not taking now")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.lfWarn)
                }
            }
            detailLine("clock", MedicationWording.schedule(medication.schedule))
            if !medication.instructions.isEmpty { detailLine("text.alignleft", medication.instructions) }
            if let refill = medication.refillNote, !refill.isEmpty { detailLine("arrow.clockwise", refill) }
            if let started = medication.startedOn, let date = LeafyDates.date(fromDay: started) {
                detailLine("calendar", "Started \(date.formatted(date: .long, time: .omitted))")
            }
        }
    }

    private func detailLine(_ symbol: String, _ text: String) -> some View {
        Label {
            Text(text).font(.lfCallout).foregroundStyle(Color.lfInkMuted).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(Color.lfInkFaint)
        }
    }

    @ViewBuilder private func history(_ medication: Medication, now: Date) -> some View {
        let days = MedicationInsights.history(for: medication, logs: store.doseLogs, days: 14, now: now)
        let range = SymptomInsights.window(days: 14, now: now)
        let counts = MedicationInsights.counts(for: medication, logs: store.doseLogs, range: range, now: now)
        VStack(alignment: .leading, spacing: LeafySpacing.m) {
            SectionHeader(title: "Last two weeks", subtitle: countsText(counts))
            if days.isEmpty {
                Text("No doses yet.")
                    .font(.lfCallout)
                    .foregroundStyle(Color.lfInkMuted)
            }
            ForEach(days) { day in
                VStack(alignment: .leading, spacing: LeafySpacing.xs) {
                    Text(TodayWording.day(day.day, now: now))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.lfInkMuted)
                        .accessibilityAddTraits(.isHeader)
                    VStack(spacing: 0) {
                        ForEach(day.entries) { entry in
                            MedicationHistoryRow(entry: entry, medication: medication, now: now,
                                                 onLog: { status in log(medication, entry: entry, status: status) },
                                                 onUndo: entry.logId.map { id in { store.delete(DoseLog.self, id: id) } })
                            if entry.id != day.entries.last?.id {
                                Divider().overlay(Color.lfHairline).padding(.leading, LeafySpacing.l)
                            }
                        }
                    }
                    .background(Color.lfSurface1, in: RoundedRectangle(cornerRadius: LeafyRadius.card, style: .continuous))
                }
            }
        }
    }

    private func log(_ medication: Medication, entry: MedicationHistoryEntry, status: DoseStatus) {
        undo = MedicationDoseActions.log(medication, scheduledFor: entry.time, status: status, store: store)
    }

    private func countsText(_ counts: MedicationDoseCounts) -> String? {
        guard let percent = counts.percent else {
            return counts.extra > 0 ? "Logged \(counts.extra) time\(counts.extra == 1 ? "" : "s")" : nil
        }
        return "\(counts.taken) of \(counts.counted) scheduled doses taken (\(percent)%)"
    }
}

/// One history entry: time, what happened, and a quiet way to fix it.
struct MedicationHistoryRow: View {
    var entry: MedicationHistoryEntry
    var medication: Medication
    var now: Date
    var onLog: (DoseStatus) -> Void
    var onUndo: (() -> Void)?

    var body: some View {
        HStack(spacing: LeafySpacing.m) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.time.formatted(date: .omitted, time: .shortened))
                    .font(.lfBody.monospacedDigit())
                    .foregroundStyle(Color.lfInk)
                Text(stateText)
                    .font(.footnote)
                    .foregroundStyle(Color.lfInkMuted)
            }
            Spacer(minLength: LeafySpacing.s)
            if entry.state == .notLogged || entry.state == .due {
                Button("Taken") { onLog(.taken) }
                    .buttonStyle(ChipButtonStyle())
                    .accessibilityLabel("Mark \(entry.time.formatted(date: .omitted, time: .shortened)) taken")
            }
        }
        .padding(.horizontal, LeafySpacing.l)
        .padding(.vertical, LeafySpacing.s)
        .frame(minHeight: LeafySpacing.target)
        .contextMenu {
            if entry.logId == nil {
                Button { onLog(.taken) } label: { Label("Taken", systemImage: "checkmark") }
                Button { onLog(.skipped) } label: { Label("Skip", systemImage: "forward") }
            } else if let onUndo {
                Button(action: onUndo) { Label("Remove this log", systemImage: "arrow.uturn.backward") }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityActions {
            if entry.logId == nil {
                Button("Mark taken") { onLog(.taken) }
                Button("Skip") { onLog(.skipped) }
            } else if let onUndo {
                Button("Remove this log", action: onUndo)
            }
        }
    }

    private var stateText: String {
        let extra = entry.isExtra ? " (unscheduled)" : ""
        switch entry.state {
        case .taken:
            if let takenAt = entry.takenAt, !entry.isExtra {
                return "Taken at \(takenAt.formatted(date: .omitted, time: .shortened))"
            }
            return "Taken\(extra)"
        case .skipped: return "Skipped\(extra)"
        case .notLogged: return "Not logged"
        case .due: return "Due now"
        case .upcoming: return "Coming up"
        }
    }

    private var symbol: String {
        switch entry.state {
        case .taken: return "checkmark.circle.fill"
        case .skipped: return "forward.circle"
        case .notLogged: return "questionmark.circle"
        case .due: return "pill.fill"
        case .upcoming: return "pill"
        }
    }

    private var tint: Color {
        switch entry.state {
        case .taken, .due: return .lfAccent
        case .notLogged: return .lfWarn
        default: return .lfInkFaint
        }
    }
}

#Preview("Medication detail") {
    let store = LeafyStore(inMemory: true)
    SampleData.seed(store)
    return NavigationStack {
        MedicationDetailView(medicationId: store.medications.first?.id ?? "")
    }
    .environment(store)
    .environment(AppModel.shared)
    .environment(AppSettings.shared)
    .preferredColorScheme(.dark)
}
