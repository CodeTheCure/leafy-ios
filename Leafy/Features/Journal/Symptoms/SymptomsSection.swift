import LeafyCore
import SwiftUI

/// Journal → Symptoms: log (two taps or by voice), the trend chart, and every log grouped by day.
struct SymptomsSection: View {
    var now: Date

    @Environment(LeafyStore.self) private var store
    @Environment(AppModel.self) private var model

    @State private var isLogging = false
    @State private var editing: SymptomLog?
    @State private var pendingDelete: SymptomLog?
    @State private var opensAssistantAfterSheet = false
    @State private var shownDays = 30

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.xl) {
            actions
            SymptomTrendCard(logs: store.symptomLogs, now: now)
            history
        }
        .sheet(isPresented: $isLogging, onDismiss: openAssistantIfAsked) {
            SymptomLogSheet(onSayIt: {
                opensAssistantAfterSheet = true
                isLogging = false
            })
            .leafySheetRoot()
        }
        .sheet(item: $editing) { log in
            SymptomLogSheet(existing: log).leafySheetRoot()
        }
        .confirmationDialog("Delete this symptom log?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible,
            presenting: pendingDelete) { log in
            Button("Delete \(log.symptom)", role: .destructive) {
                guard store.delete(log) else { return }
                model.show("Symptom log deleted.", kind: .info)
            }
            Button("Keep it", role: .cancel) {}
        } message: { _ in
            Text("It will be removed from this iPhone and your other devices.")
        }
    }

    /// Side by side when both labels fit on one line ("Say it" keeps its natural width, "Log a
    /// symptom" takes the rest); stacked full-width otherwise (large text, narrow screens).
    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: LeafySpacing.m) {
                logButton
                    .layoutPriority(1)
                sayButton(fullWidth: false)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .lineLimit(1)
            VStack(spacing: LeafySpacing.m) {
                logButton
                sayButton(fullWidth: true)
            }
        }
    }

    private var logButton: some View {
        Button {
            isLogging = true
        } label: {
            Label("Log a symptom", systemImage: "plus")
        }
        .buttonStyle(.leafyPrimary)
    }

    private func sayButton(fullWidth: Bool) -> some View {
        Button {
            model.presentAssistant(listen: true)
        } label: {
            Label("Say it", systemImage: "mic.fill")
        }
        .buttonStyle(.leafy(.ghost, fullWidth: fullWidth))
        .accessibilityHint("Tell Leafy how you feel, like “my headache is a 4”")
    }

    private func openAssistantIfAsked() {
        guard opensAssistantAfterSheet else { return }
        opensAssistantAfterSheet = false
        model.presentAssistant(listen: true)
    }

    @ViewBuilder private var history: some View {
        let cutoff = Calendar.current.date(byAdding: .day, value: -shownDays, to: Calendar.current.startOfDay(for: now)) ?? now
        let groups = SymptomInsights.days(store.symptomLogs.filter { $0.occurredAt >= cutoff })
        let olderCount = store.symptomLogs.filter { $0.occurredAt < cutoff }.count

        if store.symptomLogs.isEmpty {
            EmptyStateView(pose: "holding-heart",
                           message: "Nothing logged yet. A quick note about how you feel helps your care team.",
                           actionTitle: "Log a symptom") { isLogging = true }
        } else {
            LazyVStack(alignment: .leading, spacing: LeafySpacing.l) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: LeafySpacing.s) {
                        Text(TodayWording.day(group.day, now: now))
                            .font(.lfHeadline)
                            .foregroundStyle(Color.lfInk)
                            .accessibilityAddTraits(.isHeader)
                        VStack(spacing: 0) {
                            ForEach(group.logs) { log in
                                SymptomRow(log: log, onEdit: { editing = log }, onDelete: { pendingDelete = log })
                                if log.id != group.logs.last?.id {
                                    Divider().overlay(Color.lfHairline).padding(.leading, LeafySpacing.l)
                                }
                            }
                        }
                        .background(Color.lfSurface1, in: RoundedRectangle(cornerRadius: LeafyRadius.card, style: .continuous))
                    }
                }
                if olderCount > 0 {
                    Button("Show older logs (\(olderCount))") { shownDays += 60 }
                        .buttonStyle(.leafy(.ghost, fullWidth: false))
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

/// One symptom log: name, time, notes and the severity badge. Tap edits; delete asks first.
struct SymptomRow: View {
    var log: SymptomLog
    var onEdit: () -> Void
    var onDelete: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: onEdit) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: LeafySpacing.s))
                : AnyLayout(HStackLayout(alignment: .center, spacing: LeafySpacing.m))
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(log.symptom)
                        .font(.lfBody.weight(.medium))
                        .foregroundStyle(Color.lfInk)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(Color.lfInkMuted)
                    if !log.notes.isEmpty {
                        Text(log.notes)
                            .font(.footnote)
                            .foregroundStyle(Color.lfInkFaint)
                            .lineLimit(3)
                    }
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: LeafySpacing.s) }
                SeverityBadge(severity: log.severity)
            }
            .padding(.horizontal, LeafySpacing.l)
            .padding(.vertical, LeafySpacing.m)
            .frame(maxWidth: .infinity, minHeight: LeafySpacing.target, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(action: onEdit) { Label("Edit", systemImage: "pencil") }
            Button(role: .destructive, action: onDelete) { Label("Delete", systemImage: "trash") }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(log.symptom), \(log.severity) of 10, \(Severity.word(for: log.severity)), \(subtitle)")
        .accessibilityValue(log.notes)
        .accessibilityHint("Double-tap to edit")
        .accessibilityAddTraits(.isButton)
        .accessibilityActions {
            Button("Edit", action: onEdit)
            Button("Delete", action: onDelete)
        }
    }

    private var subtitle: String {
        var text = log.occurredAt.formatted(date: .omitted, time: .shortened)
        if log.source == .voice || log.source == .agent { text += " · by voice" }
        return text
    }
}
