import LeafyCore
import SwiftUI

/// Create or edit a reminder: what, when (date and time), and whether it repeats daily.
struct ReminderEditorView: View {
    var reminder: Reminder?

    @Environment(LeafyStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var dueAt = ReminderEditorView.defaultDue()
    @State private var repeatRule = ReminderRepeat.none
    @State private var hasLoaded = false
    @State private var isConfirmingDelete = false
    @FocusState private var isTextFocused: Bool

    private var isNew: Bool { reminder == nil }
    private var canSave: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What to remember", text: $text, axis: .vertical)
                        .font(.lfBody)
                        .lineLimit(1...4)
                        .focused($isTextFocused)
                        .accessibilityLabel("Reminder text")
                    HStack {
                        Spacer()
                        ChatDictationControl { words in text = ChatTextJoin.append(words, to: text) }
                    }
                    ChatDictationTranscript()
                }
                .listRowBackground(Color.lfSurface1)

                Section {
                    DatePicker("Date", selection: $dueAt, displayedComponents: .date)
                    DatePicker("Time", selection: $dueAt, displayedComponents: .hourAndMinute)
                    Picker("Repeat", selection: $repeatRule) {
                        Text("Never").tag(ReminderRepeat.none)
                        Text("Every day").tag(ReminderRepeat.daily)
                    }
                } footer: {
                    Text(repeatRule == .daily
                         ? "Leafy reminds you every day at \(dueAt.formatted(date: .omitted, time: .shortened))."
                         : "Leafy sends a notification at this time.")
                }
                .listRowBackground(Color.lfSurface1)

                if let reminder, reminder.kind == .timer {
                    Section {
                        Text("This is a timer. Changing the time turns it into a reminder at that time.")
                            .font(.footnote)
                            .foregroundStyle(Color.lfInkMuted)
                    }
                    .listRowBackground(Color.lfSurface1)
                }

                if !isNew {
                    Section {
                        Button("Delete reminder", role: .destructive) { isConfirmingDelete = true }
                            .frame(minHeight: LeafySpacing.target)
                    }
                    .listRowBackground(Color.lfSurface1)
                }
            }
            .scrollContentBackground(.hidden)
            .leafyScreenBackground()
            .navigationTitle(isNew ? "New reminder" : "Edit reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!canSave).fontWeight(.semibold)
                }
            }
            .confirmationDialog("Delete this reminder?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("Delete reminder", role: .destructive) {
                    if let reminder, !store.delete(reminder) { return }
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
            .onAppear(perform: load)
        }
        .presentationBackground(Color.lfBgRaised)
    }

    private func load() {
        guard !hasLoaded else { return }
        hasLoaded = true
        guard let reminder else {
            isTextFocused = true
            return
        }
        text = reminder.text
        dueAt = reminder.dueAt
        repeatRule = reminder.repeatRule
    }

    private func save() {
        DictationTake.commit()
        guard canSave else { return }
        let next = ReminderDraft.reminder(from: reminder, text: text, dueAt: dueAt, repeatRule: repeatRule)
        guard store.save(next) else { return }
        let when = ReminderFormat.when(next)
        AppModel.shared.show("Reminder saved: \(when.prefix(1).lowercased() + when.dropFirst()).", kind: .success)
        dismiss()
    }

    /// The next whole hour.
    static func defaultDue(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let hour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        return calendar.date(byAdding: .hour, value: 1, to: hour) ?? now
    }
}

enum ReminderDraft {
    static func reminder(from existing: Reminder?, text: String, dueAt: Date, repeatRule: ReminderRepeat,
                         now: Date = Date()) -> Reminder {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var next = existing else {
            return Reminder(text: clean, dueAt: dueAt, repeatRule: repeatRule, createdAt: now)
        }
        let timeChanged = next.dueAt != dueAt
        next.text = clean
        next.repeatRule = repeatRule
        if timeChanged {
            next.dueAt = dueAt
            if next.kind == .timer { next.kind = .reminder }
            if dueAt > now || repeatRule == .daily {
                next.status = .scheduled
                next.firedAt = nil
            }
        }
        return next
    }
}

#Preview {
    ReminderEditorView(reminder: nil).notesPreviewEnvironment()
}
