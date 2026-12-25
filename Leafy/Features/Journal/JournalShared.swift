import LeafyCore
import SwiftUI

/// Screens pushed from Today and Journal.
enum JournalRoute: Hashable {
    case medication(String)
    case appointment(String)
}

extension View {
    /// Registers the Journal detail screens on the enclosing `NavigationStack`.
    func journalDestinations() -> some View {
        navigationDestination(for: JournalRoute.self) { route in
            switch route {
            case .medication(let id): MedicationDetailView(medicationId: id)
            case .appointment(let id): AppointmentDetailView(appointmentId: id)
            }
        }
    }
}

/// Wrapping row layout for chips (symptoms, weekdays, filters).
struct JournalFlowLayout: Layout {
    var spacing: CGFloat = LeafySpacing.s
    var lineSpacing: CGFloat = LeafySpacing.s

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
                x += min(size.width, bounds.width) + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let itemWidth = min(size.width, width)
            let needed = current.indices.isEmpty ? itemWidth : current.width + spacing + itemWidth
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? itemWidth : current.width + spacing + itemWidth
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

// MARK: - Dose logging with undo

/// A just-logged dose that can be taken back.
struct MedicationUndo: Identifiable, Equatable {
    let id = UUID()
    var logId: String
    var message: String
}

@MainActor
enum MedicationDoseActions {
    /// Logs a scheduled dose as taken or skipped and returns the undo handle, or nil when it could not
    /// be saved (the store has already told the person).
    static func log(_ dose: ScheduledDose, status: DoseStatus, store: LeafyStore, now: Date = Date()) -> MedicationUndo? {
        log(medicationId: dose.medicationId, name: dose.medicationName, scheduledFor: dose.scheduledFor, status: status,
            store: store, now: now)
    }

    /// Logs a past scheduled time (from a medication's history) as taken or skipped.
    static func log(_ medication: Medication, scheduledFor: Date, status: DoseStatus, store: LeafyStore,
                    now: Date = Date()) -> MedicationUndo? {
        log(medicationId: medication.id, name: medication.name, scheduledFor: scheduledFor, status: status, store: store, now: now)
    }

    /// Nothing is logged twice: a widget or Siri may have logged the dose while this screen was open.
    private static func log(medicationId: String, name: String, scheduledFor: Date, status: DoseStatus, store: LeafyStore,
                            now: Date) -> MedicationUndo? {
        guard !WidgetBridge.hasLog(in: store, medicationId: medicationId, scheduledFor: scheduledFor) else { return nil }
        guard let log = store.logDose(medicationId: medicationId, scheduledFor: scheduledFor, status: status, at: now) else {
            return nil
        }
        let message = status == .skipped ? "\(name) skipped." : "\(name) marked taken."
        UIAccessibility.post(notification: .announcement, argument: "\(message) Undo is available.")
        return MedicationUndo(logId: log.id, message: message)
    }

    /// Logs an unscheduled dose ("when needed" or extra) taken now.
    static func logNow(_ medication: Medication, store: LeafyStore, now: Date = Date()) -> MedicationUndo? {
        guard let log = store.logDose(medicationId: medication.id, scheduledFor: nil, status: .taken, at: now) else { return nil }
        let message = "\(medication.name) logged at \(now.formatted(date: .omitted, time: .shortened))."
        UIAccessibility.post(notification: .announcement, argument: "\(message) Undo is available.")
        return MedicationUndo(logId: log.id, message: message)
    }

    /// Returns the undo handle to keep showing: nil once it is undone, the same one when that failed.
    static func undo(_ undo: MedicationUndo, store: LeafyStore) -> MedicationUndo? {
        guard store.delete(DoseLog.self, id: undo.logId) else { return undo }
        UIAccessibility.post(notification: .announcement, argument: "Undone.")
        return nil
    }
}

/// Stays until the person dismisses it or does something else — nothing times out.
struct MedicationUndoBanner: View {
    var undo: MedicationUndo
    var onUndo: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        HStack(spacing: LeafySpacing.m) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color.lfAccent)
                .accessibilityHidden(true)
            Text(undo.message)
                .font(.lfCallout)
                .foregroundStyle(Color.lfInk)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: LeafySpacing.s)
            Button("Undo", action: onUndo)
                .buttonStyle(ChipButtonStyle())
                .accessibilityHint("Removes what you just logged")
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.lfInkMuted)
                    .frame(width: LeafySpacing.target, height: LeafySpacing.target)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Dismiss")
        }
        .padding(.leading, LeafySpacing.l)
        .padding(.trailing, LeafySpacing.xs)
        .padding(.vertical, LeafySpacing.xs)
        .background(Color.lfSurface3, in: RoundedRectangle(cornerRadius: LeafyRadius.control, style: .continuous))
        .padding(.horizontal, LeafySpacing.l)
        .padding(.bottom, LeafySpacing.s)
    }
}

/// One scheduled dose. Open doses: the whole row (or its "Taken" pill) logs it; Skip is in the
/// context menu and VoiceOver actions. Logged doses can be undone from the context menu.
struct MedicationDoseRow: View {
    var dose: ScheduledDose
    var now: Date
    /// Show a "Taken" pill and make the row tappable (today's doses only).
    var isActionable = true
    var takenAt: Date?
    var onLog: (DoseStatus) -> Void
    var onUndoLog: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if dose.isOpen && isActionable {
                Button { onLog(.taken) } label: { content }
                    .buttonStyle(.plain)
                    .accessibilityHint("Double-tap to mark taken")
            } else {
                content.accessibilityElement(children: .ignore)
            }
        }
        .contextMenu { menu }
        .accessibilityLabel(accessibilityText)
        .accessibilityActions {
            if dose.isOpen {
                Button("Mark taken") { onLog(.taken) }
                Button("Skip") { onLog(.skipped) }
            } else if let onUndoLog {
                Button("Undo") { onUndoLog() }
            }
        }
    }

    @ViewBuilder private var menu: some View {
        if dose.isOpen {
            Button { onLog(.taken) } label: { Label("Taken", systemImage: "checkmark") }
            Button { onLog(.skipped) } label: { Label("Skip", systemImage: "forward") }
        } else if let onUndoLog {
            Button(action: onUndoLog) { Label(dose.state == .skipped ? "Undo skip" : "Undo taken", systemImage: "arrow.uturn.backward") }
        }
    }

    private var content: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: LeafySpacing.s))
            : AnyLayout(HStackLayout(spacing: LeafySpacing.m))
        return layout {
            HStack(spacing: LeafySpacing.m) {
                stateIcon
                VStack(alignment: .leading, spacing: 2) {
                    Text(dose.medicationName)
                        .font(.lfBody.weight(.medium))
                        .foregroundStyle(dose.isOpen ? Color.lfInk : Color.lfInkMuted)
                        .strikethrough(dose.state == .skipped, color: .lfInkFaint)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(Color.lfInkMuted)
                    }
                }
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: LeafySpacing.s) }
            trailing
        }
        .frame(minHeight: LeafySpacing.target)
        .padding(.vertical, LeafySpacing.xs)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var trailing: some View {
        if dose.isOpen && isActionable {
            Text("Taken")
                .font(.lfCallout.weight(.semibold))
                .padding(.horizontal, LeafySpacing.l)
                .frame(minHeight: LeafySpacing.target)
                .foregroundStyle(Color.lfInk)
                .background(Color.lfGhost, in: Capsule())
        } else {
            Text(TodayWording.when(dose.scheduledFor, now: now))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Color.lfInkFaint)
        }
    }

    private var stateIcon: some View {
        let (symbol, tint): (String, Color) = {
            switch dose.state {
            case .due: return ("pill.fill", .lfAccent)
            case .upcoming: return ("pill", .lfInkMuted)
            case .taken: return ("checkmark.circle.fill", .lfAccent)
            case .skipped: return ("forward.circle", .lfInkFaint)
            case .notLogged: return ("questionmark.circle", .lfWarn)
            }
        }()
        return IconChip(systemName: symbol, tint: tint, size: 36)
    }

    private var detail: String {
        var parts: [String] = []
        if !dose.dose.isEmpty { parts.append(dose.dose) }
        switch dose.state {
        case .taken:
            if let takenAt { parts.append("Taken \(takenAt.formatted(date: .omitted, time: .shortened))") } else { parts.append("Taken") }
        case .skipped: parts.append("Skipped")
        case .notLogged: parts.append("\(TodayWording.when(dose.scheduledFor, now: now)) · Not logged")
        case .due: parts.append("\(TodayWording.when(dose.scheduledFor, now: now)) · Due now")
        case .upcoming: if isActionable { parts.append(TodayWording.when(dose.scheduledFor, now: now)) }
        }
        return parts.joined(separator: " · ")
    }

    private var accessibilityText: String {
        let when = TodayWording.when(dose.scheduledFor, now: now)
        let dosePart = dose.dose.isEmpty ? "" : " \(dose.dose)"
        return "\(dose.medicationName)\(dosePart), \(when), \(TodayWording.doseState(dose))"
    }
}
