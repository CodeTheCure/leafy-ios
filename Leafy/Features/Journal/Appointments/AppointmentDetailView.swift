import LeafyCore
import SwiftUI

/// One appointment: when and where, the "questions to ask" list (add, edit, reorder, swipe to
/// delete, "Help me think of questions"), notes after the visit, the visit summary, edit, delete.
struct AppointmentDetailView: View {
    var appointmentId: String

    @Environment(LeafyStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    @State private var newQuestion = ""
    @State private var editingIndex: Int?
    @State private var questionDraft = ""
    @State private var pendingQuestionDelete: Int?
    @State private var isSuggesting = false
    @State private var isShowingSummary = false
    @State private var opensAssistantAfterSheet = false
    @State private var notesDraft = FieldDraft("")
    @State private var notesLoadedFor: String?
    @State private var editMode: EditMode = .inactive
    @FocusState private var questionFieldFocused: Bool
    @FocusState private var notesFocused: Bool

    private var appointment: Appointment? { store.item(Appointment.self, id: appointmentId) }

    private var screen: some View {
        Group {
            if let appointment {
                list(appointment)
            } else {
                EmptyStateView(pose: "confused", message: "This appointment was deleted.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .leafyScreenBackground()
            }
        }
        .navigationTitle(appointment?.title ?? "Appointment")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            TalkToLeafyToolbarItem()
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") { isEditing = true }
                    .disabled(appointment == nil)
            }
        }
        .sheet(isPresented: $isEditing) {
            AppointmentEditor(appointment: appointment).leafySheetRoot()
        }
        .sheet(isPresented: $isSuggesting, onDismiss: openAssistantIfAsked) {
            if let appointment {
                AppointmentQuestionSuggester(appointment: appointment, onAdd: { addQuestions($0) }, onTalkInstead: {
                    opensAssistantAfterSheet = true
                    isSuggesting = false
                })
                .leafySheetRoot()
            }
        }
        .sheet(isPresented: $isShowingSummary) {
            VisitSummarySheet(focus: appointment).leafySheetRoot()
        }
    }

    var body: some View {
        screen
        .alert("Edit question", isPresented: Binding(get: { editingIndex != nil }, set: { if !$0 { editingIndex = nil } })) {
            TextField("Question", text: $questionDraft)
            Button("Save") { saveEditedQuestion() }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this question?", isPresented: Binding(
            get: { pendingQuestionDelete != nil }, set: { if !$0 { pendingQuestionDelete = nil } }),
            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let index = pendingQuestionDelete { removeQuestion(at: index) }
            }
            Button("Keep it", role: .cancel) {}
        }
        .confirmationDialog("Delete \(appointment?.title ?? "this appointment")?", isPresented: $isConfirmingDelete,
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let appointment else { return }
                guard store.delete(appointment) else { return }
                model.show("\(appointment.title) deleted.", kind: .info)
                dismiss()
            }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text("Its questions and notes go too. This can't be undone.")
        }
        .onAppear(perform: loadNotes)
        .onChange(of: appointment?.notes) { _, notes in
            if let notes { notesDraft.absorb(notes) }
        }
        .onDisappear(perform: saveNotesIfChanged)
    }

    private func list(_ appointment: Appointment) -> some View {
        List {
            infoSection(appointment)
            questionsSection(appointment)
            notesSection(appointment)
            Section {
                Button {
                    saveNotesIfChanged()
                    isShowingSummary = true
                } label: {
                    Label("Prepare a visit summary", systemImage: "doc.richtext")
                        .frame(minHeight: LeafySpacing.target)
                }
                .accessibilityHint("The last two weeks of symptoms, medicines and these questions, ready to share")
            } footer: {
                Text("Your last two weeks of symptoms and medicines, with these questions, as a PDF you can share.")
            }
            .listRowBackground(Color.lfSurface1)
            Section {
                Button("Delete appointment", role: .destructive) { isConfirmingDelete = true }
                    .frame(minHeight: LeafySpacing.target)
            }
            .listRowBackground(Color.lfSurface1)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .environment(\.editMode, $editMode)
        .leafyScreenBackground()
        .tint(Color.lfAccent)
    }

    private func infoSection(_ appointment: Appointment) -> some View {
        Section {
            VStack(alignment: .leading, spacing: LeafySpacing.xs) {
                Text(appointment.title)
                    .font(.lfTitle)
                    .foregroundStyle(Color.lfInk)
                    .accessibilityAddTraits(.isHeader)
                Text(AppointmentWording.when(appointment))
                    .font(.lfCallout)
                    .foregroundStyle(Color.lfInkMuted)
            }
            .padding(.vertical, LeafySpacing.xs)
            if !appointment.provider.isEmpty {
                Label(appointment.provider, systemImage: "person")
                    .font(.lfCallout).foregroundStyle(Color.lfInk)
                    .frame(minHeight: LeafySpacing.target)
            }
            if !appointment.location.isEmpty {
                Label(appointment.location, systemImage: "mappin.and.ellipse")
                    .font(.lfCallout).foregroundStyle(Color.lfInk)
                    .frame(minHeight: LeafySpacing.target)
            }
        }
        .listRowBackground(Color.lfSurface1)
    }

    private func questionsSection(_ appointment: Appointment) -> some View {
        Section {
            if appointment.questions.isEmpty {
                Text("No questions yet. Add what you want to ask, so you don't have to remember on the day.")
                    .font(.lfCallout)
                    .foregroundStyle(Color.lfInkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(appointment.questions.indices, id: \.self) { index in
                let question = appointment.questions[index]
                Button {
                    questionDraft = question
                    editingIndex = index
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: LeafySpacing.s) {
                        Text("\(index + 1).")
                            .font(.lfCallout.monospacedDigit())
                            .foregroundStyle(Color.lfInkFaint)
                            .accessibilityHidden(true)
                        Text(question)
                            .font(.lfBody)
                            .foregroundStyle(Color.lfInk)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, minHeight: LeafySpacing.target, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Question \(index + 1): \(question)")
                .accessibilityHint("Double-tap to edit")
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) { pendingQuestionDelete = index } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    Button {
                        questionDraft = question
                        editingIndex = index
                    } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                    .tint(.lfInfo)
                }
                .accessibilityActions {
                    Button("Edit") {
                        questionDraft = question
                        editingIndex = index
                    }
                    Button("Delete") { pendingQuestionDelete = index }
                    if index > 0 { Button("Move up") { moveQuestion(from: index, to: index - 1) } }
                    if index < appointment.questions.count - 1 { Button("Move down") { moveQuestion(from: index, to: index + 1) } }
                }
            }
            .onMove { from, to in
                update { $0.questions.move(fromOffsets: from, toOffset: to) }
            }
            .onDelete { offsets in
                pendingQuestionDelete = offsets.first
            }

            HStack(spacing: LeafySpacing.s) {
                TextField("Add a question", text: $newQuestion, axis: .vertical)
                    .lineLimit(1...4)
                    .submitLabel(.done)
                    .focused($questionFieldFocused)
                    .onSubmit(addTypedQuestion)
                    .frame(minHeight: LeafySpacing.target)
                Button("Add", action: addTypedQuestion)
                    .buttonStyle(ChipButtonStyle())
                    .disabled(newQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .moveDisabled(true)
            .deleteDisabled(true)

            Button {
                isSuggesting = true
            } label: {
                Label("Help me think of questions", systemImage: "sparkles")
                    .frame(minHeight: LeafySpacing.target)
            }
            .moveDisabled(true)
            .deleteDisabled(true)
        } header: {
            HStack {
                Text("Questions to ask")
                Spacer()
                if appointment.questions.count > 1 {
                    Button(editMode.isEditing ? "Done" : "Reorder") {
                        withAnimation(LeafyMotion.reduced) {
                            editMode = editMode.isEditing ? .inactive : .active
                        }
                    }
                    .font(.footnote.weight(.semibold))
                    .textCase(nil)
                    .buttonStyle(TextLinkButtonStyle())
                }
            }
        }
        .listRowBackground(Color.lfSurface1)
    }

    private func notesSection(_ appointment: Appointment) -> some View {
        Section {
            TextField("What the care team said, next steps…", text: $notesDraft.value, axis: .vertical)
                .lineLimit(3...12)
                .focused($notesFocused)
                .frame(minHeight: LeafySpacing.target)
                .accessibilityLabel("Notes after the visit")
            if notesDraft.isEdited {
                Button("Save notes") {
                    saveNotesIfChanged()
                    notesFocused = false
                }
                .frame(minHeight: LeafySpacing.target)
            }
        } header: {
            Text("Notes after the visit")
        }
        .listRowBackground(Color.lfSurface1)
    }

    // MARK: - Changes

    @discardableResult
    private func update(_ change: (inout Appointment) -> Void) -> Bool {
        guard var next = appointment else { return false }
        change(&next)
        next.updatedAt = Date()
        return store.save(next)
    }

    private func addTypedQuestion() {
        let text = newQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard addQuestions([text]) else { return }
        newQuestion = ""
        questionFieldFocused = true
    }

    @discardableResult
    private func addQuestions(_ questions: [String]) -> Bool {
        guard update({ $0.questions += questions }) else { return false }
        let message = questions.count == 1 ? "Question added." : "\(questions.count) questions added."
        UIAccessibility.post(notification: .announcement, argument: message)
        return true
    }

    private func saveEditedQuestion() {
        guard let index = editingIndex else { return }
        let text = questionDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        editingIndex = nil
        guard !text.isEmpty else { return }
        update { appointment in
            guard appointment.questions.indices.contains(index) else { return }
            appointment.questions[index] = text
        }
    }

    private func removeQuestion(at index: Int) {
        update { appointment in
            guard appointment.questions.indices.contains(index) else { return }
            appointment.questions.remove(at: index)
        }
        pendingQuestionDelete = nil
    }

    private func moveQuestion(from: Int, to: Int) {
        update { appointment in
            guard appointment.questions.indices.contains(from), appointment.questions.indices.contains(to) else { return }
            appointment.questions.swapAt(from, to)
        }
    }

    private func loadNotes() {
        guard let appointment, notesLoadedFor != appointment.id else { return }
        notesLoadedFor = appointment.id
        notesDraft = FieldDraft(appointment.notes)
    }

    private func saveNotesIfChanged() {
        guard let appointment else { return }
        notesDraft.absorb(appointment.notes)
        guard notesDraft.isEdited else { return }
        let trimmed = notesDraft.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard update({ $0.notes = trimmed }) else { return }
        notesDraft.didSave(trimmed)
    }

    private func openAssistantIfAsked() {
        guard opensAssistantAfterSheet else { return }
        opensAssistantAfterSheet = false
        model.presentAssistant(listen: true)
    }
}

enum AppointmentWording {
    /// "Friday 28 November, 10:30 – 11:15 AM" style, in the person's locale.
    static func when(_ appointment: Appointment) -> String {
        let start = appointment.startsAt.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute())
        guard let end = appointment.endsAt else { return start }
        let calendar = Calendar.current
        if calendar.isDate(end, inSameDayAs: appointment.startsAt) {
            return "\(start) – \(end.formatted(date: .omitted, time: .shortened))"
        }
        return "\(start) – \(end.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()))"
    }
}

#Preview("Appointment detail") {
    let store = LeafyStore(inMemory: true)
    SampleData.seed(store)
    return NavigationStack {
        AppointmentDetailView(appointmentId: store.appointments.first?.id ?? "")
    }
    .environment(store)
    .environment(AppModel.shared)
    .environment(AppSettings.shared)
    .preferredColorScheme(.dark)
}
