import LeafyCore
import SwiftUI

/// Log a symptom in two taps: pick a chip, then Save (severity defaults to 5). Also edits an
/// existing log (name, severity, notes, time) and deletes it after a confirmation.
struct SymptomLogSheet: View {
    /// Set to edit an existing log.
    var existing: SymptomLog?
    /// Called when the person picks "Say it": the parent closes this sheet and opens the assistant.
    var onSayIt: (() -> Void)?

    @Environment(LeafyStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var path: [Step] = []
    @State private var symptom = ""
    @State private var severity = 5
    @State private var notes = ""
    @State private var occurredAt = Date()
    @State private var otherText = ""
    @State private var isConfirmingDelete = false
    @State private var savedCount = 0
    @FocusState private var otherFocused: Bool

    private enum Step: Hashable { case details }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if existing != nil {
                    details
                } else {
                    chooser
                }
            }
            .navigationDestination(for: Step.self) { _ in details }
        }
        .leafyHaptic(savedCount)
        .onAppear(perform: load)
    }

    private func load() {
        guard let existing else { return }
        symptom = existing.symptom
        severity = existing.severity
        notes = existing.notes
        occurredAt = existing.occurredAt
    }

    // MARK: Step 1 — what

    private var chooser: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LeafySpacing.xl) {
                Text("What are you feeling?")
                    .font(.lfTitle)
                    .foregroundStyle(Color.lfInk)
                    .accessibilityAddTraits(.isHeader)

                JournalFlowLayout {
                    ForEach(SymptomCatalog.chips(recent: store.symptomLogs), id: \.self) { name in
                        Button(name) { choose(name) }
                            .buttonStyle(ChipButtonStyle())
                            .accessibilityHint("Then choose how strong it is")
                    }
                }

                VStack(alignment: .leading, spacing: LeafySpacing.s) {
                    Text("Something else")
                        .font(.lfHeadline)
                        .foregroundStyle(Color.lfInk)
                    HStack(spacing: LeafySpacing.s) {
                        TextField("Other…", text: $otherText)
                            .textInputAutocapitalization(.sentences)
                            .submitLabel(.next)
                            .focused($otherFocused)
                            .onSubmit { chooseOther() }
                            .padding(.horizontal, LeafySpacing.m)
                            .frame(minHeight: LeafySpacing.target)
                            .background(Color.lfSurface2, in: RoundedRectangle(cornerRadius: LeafyRadius.control, style: .continuous))
                        Button("Next") { chooseOther() }
                            .buttonStyle(.leafy(.ghost, fullWidth: false))
                            .disabled(otherText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if let onSayIt {
                    Button {
                        onSayIt()
                    } label: {
                        Label("Say it instead", systemImage: "mic.fill")
                    }
                    .buttonStyle(.leafyGhost)
                    .accessibilityHint("Opens Leafy to listen")
                }
            }
            .padding(LeafySpacing.l)
        }
        .leafyScreenBackground()
        .navigationTitle("Log a symptom")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
    }

    private func choose(_ name: String) {
        symptom = name
        path = [.details]
    }

    private func chooseOther() {
        let trimmed = otherText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        otherFocused = false
        choose(SymptomCatalog.displayName(trimmed))
    }

    // MARK: Step 2 — how strong

    private var details: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LeafySpacing.xl) {
                if existing != nil {
                    JournalField(title: "Symptom") {
                        TextField("Symptom", text: $symptom)
                            .textInputAutocapitalization(.sentences)
                            .journalFieldBackground()
                    }
                } else {
                    Text(symptom)
                        .font(.lfTitle)
                        .foregroundStyle(Color.lfInk)
                        .accessibilityAddTraits(.isHeader)
                }

                SymptomSeverityControl(severity: $severity)

                if SymptomSafety.shouldNudge(symptom: symptom, severity: severity) {
                    SymptomSafetyCard()
                        .transition(.opacity)
                }

                JournalField(title: "Notes", subtitle: "Optional") {
                    TextField("Anything that helps or makes it worse", text: $notes, axis: .vertical)
                        .lineLimit(2...6)
                        .journalFieldBackground()
                }

                JournalField(title: "When") {
                    HStack {
                        DatePicker("When", selection: $occurredAt, in: ...Date().addingTimeInterval(60 * 60),
                                   displayedComponents: [.date, .hourAndMinute])
                            .labelsHidden()
                        Spacer()
                        Button("Now") { occurredAt = Date() }
                            .buttonStyle(ChipButtonStyle())
                            .accessibilityHint("Sets the time to now")
                    }
                }

                Button(existing == nil ? "Save" : "Save changes", action: save)
                    .buttonStyle(.leafyPrimary)
                    .disabled(symptom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if existing != nil {
                    Button("Delete this log", role: .destructive) { isConfirmingDelete = true }
                        .buttonStyle(.leafyDanger)
                }
            }
            .padding(LeafySpacing.l)
            .animation(LeafyMotion.reduced, value: SymptomSafety.shouldNudge(symptom: symptom, severity: severity))
        }
        .scrollDismissesKeyboard(.interactively)
        .leafyScreenBackground()
        .navigationTitle(existing == nil ? "How strong?" : "Edit symptom")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if existing != nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save)
                    .disabled(symptom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .confirmationDialog("Delete this symptom log?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: delete)
            Button("Keep it", role: .cancel) {}
        } message: {
            Text("It will be removed from this iPhone and your other devices.")
        }
    }

    private func save() {
        let name = SymptomCatalog.displayName(symptom)
        guard !name.isEmpty else { return }
        var log = existing ?? SymptomLog(symptom: name, severity: severity, source: .manual)
        log.symptom = name
        log.severity = Severity.clamp(severity)
        log.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        log.occurredAt = occurredAt
        guard store.save(log) else { return }
        savedCount += 1
        let word = Severity.word(for: severity).lowercased()
        model.show(existing == nil ? "\(name) logged, \(word)." : "Changes saved.", kind: .success)
        dismiss()
    }

    private func delete() {
        guard let existing else { return }
        guard store.delete(existing) else { return }
        model.show("Symptom log deleted.", kind: .info)
        dismiss()
    }
}

/// Big 0–10 slider with the number and the word, plus − / + buttons for unsteady hands.
struct SymptomSeverityControl: View {
    @Binding var severity: Int

    var body: some View {
        VStack(spacing: LeafySpacing.m) {
            VStack(spacing: 2) {
                Text("\(severity)")
                    .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.lfInk)
                    .contentTransition(.numericText())
                Text(Severity.word(for: severity))
                    .font(.lfHeadline)
                    .foregroundStyle(tint)
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: LeafySpacing.s) {
                stepButton("minus", label: "Less", delta: -1)
                Slider(value: Binding(get: { Double(severity) }, set: { severity = Severity.clamp(Int($0.rounded())) }),
                       in: 0...10, step: 1)
                    .tint(tint)
                    .frame(minHeight: LeafySpacing.target)
                stepButton("plus", label: "More", delta: 1)
            }
            HStack {
                Text("None")
                Spacer()
                Text("Worst possible")
            }
            .font(.footnote)
            .foregroundStyle(Color.lfInkFaint)
            .padding(.horizontal, LeafySpacing.target + LeafySpacing.s)
        }
        .padding(LeafySpacing.l)
        .background(Color.lfSurface1, in: RoundedRectangle(cornerRadius: LeafyRadius.card, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Severity")
        .accessibilityValue("\(severity) of 10, \(Severity.word(for: severity))")
        .accessibilityHint("Swipe up or down to change")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: severity = Severity.clamp(severity + 1)
            case .decrement: severity = Severity.clamp(severity - 1)
            @unknown default: break
            }
        }
    }

    private func stepButton(_ symbol: String, label: String, delta: Int) -> some View {
        Button {
            severity = Severity.clamp(severity + delta)
        } label: {
            Image(systemName: symbol)
                .font(.lfHeadline)
                .foregroundStyle(Color.lfInk)
                .frame(width: LeafySpacing.target, height: LeafySpacing.target)
                .background(Color.lfGhost, in: Circle())
                .leafyIconInCircle()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var tint: Color {
        switch severity {
        case ..<4: return .lfAccent
        case 4..<7: return .lfWarn
        default: return .lfDanger
        }
    }
}

/// Calm emergency awareness. Shown, never blocking.
struct SymptomSafetyCard: View {
    var body: some View {
        HStack(alignment: .top, spacing: LeafySpacing.m) {
            Image(systemName: "phone.circle")
                .font(.title2)
                .foregroundStyle(Color.lfWarn)
                .accessibilityHidden(true)
            Text(SymptomSafety.message)
                .font(.lfCallout)
                .foregroundStyle(Color.lfInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(LeafySpacing.l)
        .background(Color.lfWarn.opacity(0.12), in: RoundedRectangle(cornerRadius: LeafyRadius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// A titled form field on the dark surfaces.
struct JournalField<Content: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: LeafySpacing.s) {
                Text(title).font(.lfHeadline).foregroundStyle(Color.lfInk)
                if let subtitle {
                    Text(subtitle).font(.footnote).foregroundStyle(Color.lfInkFaint)
                }
            }
            content
        }
    }
}

extension View {
    /// Text field chrome for Journal forms: surface-2, control radius, 44 pt tall.
    func journalFieldBackground() -> some View {
        padding(.horizontal, LeafySpacing.m)
            .padding(.vertical, LeafySpacing.s + 2)
            .frame(minHeight: LeafySpacing.target)
            .background(Color.lfSurface2, in: RoundedRectangle(cornerRadius: LeafyRadius.control, style: .continuous))
    }
}

#Preview("Log a symptom") {
    let store = LeafyStore(inMemory: true)
    SampleData.seed(store)
    return SymptomLogSheet(onSayIt: {})
        .environment(store)
        .environment(AppModel.shared)
        .environment(AppSettings.shared)
        .preferredColorScheme(.dark)
}
