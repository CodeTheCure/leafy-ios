import LeafyCore
import SwiftUI

/// Add or edit a medication: name, dose, form, times, days, instructions, start date, refill note,
/// active. Deleting asks first.
struct MedicationEditor: View {
    var medication: Medication?

    @Environment(LeafyStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var dose = ""
    @State private var form = ""
    @State private var times: [MedicationTimeEntry] = []
    @State private var everyDay = true
    @State private var weekdays: Set<Int> = [1, 2, 3, 4, 5]
    @State private var instructions = ""
    @State private var hasStartDate = false
    @State private var startedOn = Date()
    @State private var refillNote = ""
    @State private var active = true
    @State private var isConfirmingDelete = false
    @State private var loaded = false

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !trimmedName.isEmpty && (everyDay || !weekdays.isEmpty || times.isEmpty) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, like Ondansetron", text: $name)
                        .textInputAutocapitalization(.words)
                        .frame(minHeight: LeafySpacing.target)
                        .accessibilityLabel("Name")
                    TextField("Dose, like 8 mg", text: $dose)
                        .frame(minHeight: LeafySpacing.target)
                        .accessibilityLabel("Dose")
                    Picker("Form", selection: $form) {
                        Text("Not set").tag("")
                        ForEach(formChoices, id: \.self) { choice in
                            Text(choice.capitalized).tag(choice)
                        }
                    }
                    .frame(minHeight: LeafySpacing.target)
                } header: {
                    Text("Medicine")
                }
                .listRowBackground(Color.lfSurface1)

                timesSection
                daysSection

                Section {
                    TextField("Like “with food”", text: $instructions, axis: .vertical)
                        .lineLimit(1...4)
                        .frame(minHeight: LeafySpacing.target)
                        .accessibilityLabel("Instructions")
                    TextField("Refill note, like “refill on the 12th”", text: $refillNote)
                        .frame(minHeight: LeafySpacing.target)
                        .accessibilityLabel("Refill note")
                } header: {
                    Text("Notes")
                }
                .listRowBackground(Color.lfSurface1)

                Section {
                    Toggle("Has a start date", isOn: $hasStartDate.animation(LeafyMotion.reduced))
                        .frame(minHeight: LeafySpacing.target)
                    if hasStartDate {
                        DatePicker("Started on", selection: $startedOn, displayedComponents: .date)
                            .frame(minHeight: LeafySpacing.target)
                    }
                    Toggle("Taking this now", isOn: $active)
                        .frame(minHeight: LeafySpacing.target)
                } footer: {
                    Text("Turn off “Taking this now” to keep the history without reminders.")
                }
                .listRowBackground(Color.lfSurface1)

                if medication != nil {
                    Section {
                        Button("Delete medication", role: .destructive) { isConfirmingDelete = true }
                            .frame(minHeight: LeafySpacing.target)
                    }
                    .listRowBackground(Color.lfSurface1)
                }
            }
            .tint(Color.lfAccent)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .leafyScreenBackground()
            .navigationTitle(medication == nil ? "Add a medication" : "Edit medication")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!canSave)
                }
            }
            .confirmationDialog("Delete \(medication?.name ?? "this medication")?", isPresented: $isConfirmingDelete,
                                titleVisibility: .visible) {
                Button("Delete", role: .destructive, action: delete)
                Button("Keep it", role: .cancel) {}
            } message: {
                Text("Reminders for it stop. To keep its history, turn off “Taking this now” instead.")
            }
        }
        .onAppear(perform: load)
    }

    private var formChoices: [String] {
        let current = form.trimmingCharacters(in: .whitespaces).lowercased()
        var choices = MedicationForms.common
        if !current.isEmpty, !choices.contains(current) { choices.append(current) }
        return choices
    }

    private var timesSection: some View {
        Section {
            ForEach($times) { $entry in
                HStack {
                    DatePicker("Time", selection: $entry.time, displayedComponents: .hourAndMinute)
                        .frame(minHeight: LeafySpacing.target)
                    Button {
                        times.removeAll { $0.id == entry.id }
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Color.lfDanger)
                            .frame(width: LeafySpacing.target, height: LeafySpacing.target)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(entry.time.formatted(date: .omitted, time: .shortened))")
                }
            }
            Button {
                times.append(MedicationTimeEntry(time: nextSuggestedTime()))
            } label: {
                Label("Add a time", systemImage: "plus.circle")
            }
            .frame(minHeight: LeafySpacing.target)
        } header: {
            Text("Times")
        } footer: {
            Text(times.isEmpty ? "No set times means “when needed”. Log it when you take it." : "Leafy reminds you at each time.")
        }
        .listRowBackground(Color.lfSurface1)
    }

    @ViewBuilder private var daysSection: some View {
        if !times.isEmpty {
            Section {
                Toggle("Every day", isOn: $everyDay.animation(LeafyMotion.reduced))
                    .frame(minHeight: LeafySpacing.target)
                if !everyDay {
                    JournalFlowLayout(spacing: LeafySpacing.xs + 2) {
                        ForEach(0..<7, id: \.self) { weekday in
                            let isOn = weekdays.contains(weekday)
                            Button(Self.shortDay(weekday)) {
                                if isOn { weekdays.remove(weekday) } else { weekdays.insert(weekday) }
                            }
                            .buttonStyle(ChipButtonStyle(selected: isOn))
                            .accessibilityLabel(Self.fullDay(weekday))
                            .accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, LeafySpacing.xs)
                }
            } header: {
                Text("Days")
            } footer: {
                if !everyDay && weekdays.isEmpty { Text("Choose at least one day.") }
            }
            .listRowBackground(Color.lfSurface1)
        }
    }

    static func shortDay(_ weekday: Int) -> String {
        Calendar.current.shortWeekdaySymbols[weekday]
    }

    static func fullDay(_ weekday: Int) -> String {
        Calendar.current.weekdaySymbols[weekday]
    }

    private func nextSuggestedTime() -> Date {
        let calendar = Calendar.current
        let base = times.last?.time.addingTimeInterval(4 * 3600)
            ?? calendar.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()
        let hour = calendar.component(.hour, from: base)
        return calendar.date(bySettingHour: min(hour, 22), minute: calendar.component(.minute, from: base), second: 0,
                             of: Date()) ?? base
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let medication else {
            times = [MedicationTimeEntry(time: nextSuggestedTime())]
            return
        }
        name = medication.name
        dose = medication.dose
        form = medication.form?.lowercased() ?? ""
        let calendar = Calendar.current
        times = MedicationWording.sortedTimes(medication.schedule.times).compactMap { text in
            guard let clock = LeafyDates.clock(text),
                  let date = calendar.date(bySettingHour: clock.hour, minute: clock.minute, second: 0, of: Date()) else { return nil }
            return MedicationTimeEntry(time: date)
        }
        switch medication.schedule.days {
        case .daily:
            everyDay = true
        case .weekdays(let days):
            everyDay = false
            weekdays = Set(days)
        }
        instructions = medication.instructions
        if let day = medication.startedOn, let date = LeafyDates.date(fromDay: day) {
            hasStartDate = true
            startedOn = date
        }
        refillNote = medication.refillNote ?? ""
        active = medication.active
    }

    private func save() {
        guard canSave else { return }
        let clockTimes = MedicationWording.sortedTimes(times.map { LeafyDates.clockString($0.time) })
        let days: ScheduleDays = everyDay ? .daily : .weekdays(weekdays.sorted())
        let trimmedRefill = refillNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedForm = form.trimmingCharacters(in: .whitespacesAndNewlines)
        var next = medication ?? Medication(name: trimmedName, dose: "", schedule: MedicationSchedule(times: []))
        next.name = trimmedName
        next.dose = dose.trimmingCharacters(in: .whitespacesAndNewlines)
        next.form = trimmedForm.isEmpty ? nil : trimmedForm
        next.schedule = MedicationSchedule(times: clockTimes, days: days)
        next.instructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        next.startedOn = hasStartDate ? LeafyDates.day(startedOn) : nil
        next.refillNote = trimmedRefill.isEmpty ? nil : trimmedRefill
        next.active = active
        next.updatedAt = MedicationInsights.editStamp(previous: medication, isActive: active, now: Date())
        guard store.save(next) else { return }
        model.show(medication == nil ? "\(trimmedName) added." : "Changes saved.", kind: .success)
        dismiss()
    }

    private func delete() {
        guard let medication else { return }
        guard store.delete(medication) else { return }
        model.show("\(medication.name) deleted.", kind: .info)
        dismiss()
    }
}

struct MedicationTimeEntry: Identifiable, Hashable {
    let id = UUID()
    var time: Date
}

#Preview("Add medication") {
    MedicationEditor(medication: nil)
        .environment(LeafyStore(inMemory: true))
        .environment(AppModel.shared)
        .environment(AppSettings.shared)
        .preferredColorScheme(.dark)
}
