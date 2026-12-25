import LeafyCore
import SwiftUI

/// Add or edit an appointment: title, provider, location, start, optional end, notes after the visit.
struct AppointmentEditor: View {
    var appointment: Appointment?

    @Environment(LeafyStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var provider = ""
    @State private var location = ""
    @State private var startsAt = AppointmentEditor.defaultStart()
    @State private var hasEnd = false
    @State private var endsAt = AppointmentEditor.defaultStart().addingTimeInterval(3600)
    @State private var notes = ""
    @State private var loaded = false

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What is it, like “Oncology follow-up”", text: $title)
                        .textInputAutocapitalization(.sentences)
                        .frame(minHeight: LeafySpacing.target)
                        .accessibilityLabel("Title")
                    TextField("Who with, like “Dr. Rao”", text: $provider)
                        .textInputAutocapitalization(.words)
                        .frame(minHeight: LeafySpacing.target)
                        .accessibilityLabel("Provider")
                    TextField("Where", text: $location)
                        .frame(minHeight: LeafySpacing.target)
                        .accessibilityLabel("Location")
                } header: {
                    Text("Appointment")
                }
                .listRowBackground(Color.lfSurface1)

                Section {
                    DatePicker("Starts", selection: $startsAt)
                        .frame(minHeight: LeafySpacing.target)
                        .onChange(of: startsAt) { old, new in
                            // Keep the same length when the start moves.
                            if hasEnd { endsAt = endsAt.addingTimeInterval(new.timeIntervalSince(old)) }
                        }
                    Toggle("Has an end time", isOn: $hasEnd.animation(LeafyMotion.reduced))
                        .frame(minHeight: LeafySpacing.target)
                    if hasEnd {
                        DatePicker("Ends", selection: $endsAt, in: startsAt...)
                            .frame(minHeight: LeafySpacing.target)
                    }
                } header: {
                    Text("When")
                }
                .listRowBackground(Color.lfSurface1)

                Section {
                    TextField("What the care team said, next steps…", text: $notes, axis: .vertical)
                        .lineLimit(3...10)
                        .frame(minHeight: LeafySpacing.target)
                        .accessibilityLabel("Notes after the visit")
                } header: {
                    Text("Notes after the visit")
                } footer: {
                    Text("Optional. You can add these later.")
                }
                .listRowBackground(Color.lfSurface1)
            }
            .tint(Color.lfAccent)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .leafyScreenBackground()
            .navigationTitle(appointment == nil ? "Add an appointment" : "Edit appointment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(trimmedTitle.isEmpty)
                }
            }
        }
        .onAppear(perform: load)
    }

    /// Tomorrow at 9:00.
    static func defaultStart(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let appointment else { return }
        title = appointment.title
        provider = appointment.provider
        location = appointment.location
        startsAt = appointment.startsAt
        if let end = appointment.endsAt {
            hasEnd = true
            endsAt = end
        } else {
            endsAt = appointment.startsAt.addingTimeInterval(3600)
        }
        notes = appointment.notes
    }

    private func save() {
        guard !trimmedTitle.isEmpty else { return }
        var next = appointment ?? Appointment(title: trimmedTitle, startsAt: startsAt)
        next.title = trimmedTitle
        next.provider = provider.trimmingCharacters(in: .whitespacesAndNewlines)
        next.location = location.trimmingCharacters(in: .whitespacesAndNewlines)
        next.startsAt = startsAt
        next.endsAt = hasEnd ? max(endsAt, startsAt) : nil
        next.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        next.updatedAt = Date()
        guard store.save(next) else { return }
        model.show(appointment == nil ? "\(trimmedTitle) added." : "Changes saved.", kind: .success)
        dismiss()
    }
}

#Preview("Add appointment") {
    AppointmentEditor(appointment: nil)
        .environment(LeafyStore(inMemory: true))
        .environment(AppModel.shared)
        .environment(AppSettings.shared)
        .preferredColorScheme(.dark)
}
