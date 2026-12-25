import LeafyCore
import SwiftUI

/// Upcoming and done reminders and timers. Timers count down; reminders can be marked done.
struct RemindersListView: View {
    var onNew: () -> Void

    @Environment(LeafyStore.self) private var store
    @State private var editing: Reminder?
    @State private var pendingDelete: Reminder?

    var body: some View {
        // Redrawn each minute so times and "overdue" stay true while the screen is open.
        TimelineView(.everyMinute) { _ in
            list(ReminderGroups(reminders: store.reminders))
        }
    }

    private func list(_ groups: ReminderGroups) -> some View {
        List {
            if store.reminders.isEmpty {
                Section {
                    EmptyStateView(pose: "notification",
                                   message: "Reminders and timers you set, by voice or here, appear here.",
                                   actionTitle: "Add a reminder", action: onNew)
                        .listRowBackground(Color.clear)
                }
            }
            if !groups.upcoming.isEmpty {
                Section("Upcoming") {
                    ForEach(groups.upcoming) { reminder in
                        row(reminder)
                            .swipeActions(edge: .leading) {
                                Button { markDone(reminder) } label: { Label("Done", systemImage: "checkmark") }
                                    .tint(.lfAccentStrong)
                            }
                    }
                }
            }
            if !groups.done.isEmpty {
                Section("Done") {
                    ForEach(groups.done) { reminder in
                        row(reminder)
                            .swipeActions(edge: .leading) {
                                Button { markNotDone(reminder) } label: { Label("Not done", systemImage: "arrow.uturn.backward") }
                            }
                    }
                }
            }
            Section {
                Button {
                    AppModel.shared.presentAssistant(listen: true)
                } label: {
                    LeafyRow(systemImage: "mic.fill", tint: .lfAccent, title: "Ask Leafy to remind you",
                             subtitle: "Say “Remind me to call the pharmacy at 3”")
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.lfSurface1)
            }
        }
        .scrollContentBackground(.hidden)
        .sheet(item: $editing) { reminder in
            ReminderEditorView(reminder: reminder).leafySheetRoot()
        }
        .confirmationDialog("Delete this reminder?", isPresented: deleteBinding, titleVisibility: .visible,
                            presenting: pendingDelete) { reminder in
            Button("Delete “\(reminder.text)”", role: .destructive) { store.delete(reminder) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Leafy won't remind you about it. It's removed from your synced devices too.")
        }
    }

    private func row(_ reminder: Reminder) -> some View {
        ReminderRow(reminder: reminder,
                    onToggleDone: { reminder.isPending ? markDone(reminder) : markNotDone(reminder) },
                    onEdit: { editing = reminder })
            .listRowBackground(Color.lfSurface1)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) { pendingDelete = reminder } label: { Label("Delete", systemImage: "trash") }
            }
            .contextMenu {
                Button { editing = reminder } label: { Label("Edit", systemImage: "pencil") }
                Button(role: .destructive) { pendingDelete = reminder } label: { Label("Delete", systemImage: "trash") }
            }
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private func markDone(_ reminder: Reminder) {
        store.save(reminder.markedDone(at: Date()))
    }

    private func markNotDone(_ reminder: Reminder) {
        store.save(ReminderActions.markNotDone(reminder))
    }
}

/// Upcoming (scheduled) first by due time; done (fired, cancelled, missed) most recent first.
struct ReminderGroups {
    var upcoming: [Reminder]
    var done: [Reminder]

    init(reminders: [Reminder]) {
        upcoming = reminders.filter(\.isPending).sorted { $0.dueAt < $1.dueAt }
        done = reminders.filter { !$0.isPending }.sorted { ($0.firedAt ?? $0.dueAt) > ($1.firedAt ?? $1.dueAt) }
    }
}

/// State changes for reminders (pure, testable).
enum ReminderActions {
    static func markNotDone(_ reminder: Reminder) -> Reminder {
        var next = reminder
        next.status = .scheduled
        next.firedAt = nil
        return next
    }
}

struct ReminderRow: View {
    var reminder: Reminder
    var onToggleDone: () -> Void
    var onEdit: () -> Void

    var body: some View {
        HStack(spacing: LeafySpacing.m) {
            Button(action: onToggleDone) {
                Image(systemName: reminder.isPending ? "circle" : "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(reminder.isPending ? Color.lfInkMuted : Color.lfAccent)
                    .frame(width: LeafySpacing.target, height: LeafySpacing.target)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(reminder.isPending ? "Mark done" : "Mark not done")
            .accessibilityValue(reminder.text)

            Button(action: onEdit) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: LeafySpacing.xs) {
                        if reminder.kind == .timer {
                            Image(systemName: "timer").foregroundStyle(Color.lfInfo).accessibilityHidden(true)
                        }
                        Text(reminder.text)
                            .font(.lfBody)
                            .foregroundStyle(reminder.isPending ? Color.lfInk : Color.lfInkMuted)
                            .strikethrough(!reminder.isPending && reminder.status == .fired, color: .lfInkFaint)
                            .multilineTextAlignment(.leading)
                    }
                    detail
                }
                .frame(maxWidth: .infinity, minHeight: LeafySpacing.target, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Edit")
        }
    }

    @ViewBuilder
    private var detail: some View {
        if reminder.kind == .timer && reminder.isPending && reminder.dueAt > Date() {
            HStack(spacing: 4) {
                Text("Ends in")
                Text(timerInterval: Date()...reminder.dueAt, countsDown: true)
                    .monospacedDigit()
            }
            .font(.footnote)
            .foregroundStyle(Color.lfInfo)
        } else {
            Text(ReminderFormat.when(reminder))
                .font(.footnote)
                .foregroundStyle(statusTint)
        }
    }

    private var statusTint: Color {
        if reminder.status == .missed { return .lfWarn }
        if reminder.isPending && reminder.dueAt < Date() && !reminder.isRepeating { return .lfWarn }
        return .lfInkMuted
    }
}

enum ReminderFormat {
    static func when(_ reminder: Reminder, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = reminder.dueAt.formatted(date: .omitted, time: .shortened)
        switch reminder.status {
        case .fired:
            return "Done \(reminder.firedAt.map { $0.formatted(.dateTime.day().month(.abbreviated).hour().minute()) } ?? "")"
                .trimmingCharacters(in: .whitespaces)
        case .cancelled: return "Cancelled"
        case .missed: return "Missed · \(day(reminder.dueAt, now: now, calendar: calendar)) \(time)"
        default: break
        }
        if reminder.repeatRule == .daily { return "Every day at \(time)" }
        let label = "\(day(reminder.dueAt, now: now, calendar: calendar)) at \(time)"
        return reminder.dueAt < now ? "Was due \(label.prefix(1).lowercased() + label.dropFirst())" : label
    }

    static func day(_ date: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) { return "Tomorrow" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}

#Preview {
    NavigationStack { RemindersListView(onNew: {}) }.notesPreviewEnvironment()
}
