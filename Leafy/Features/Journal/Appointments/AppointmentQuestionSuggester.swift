import LeafyCore
import SwiftUI

/// "Help me think of questions": Leafy's AI suggests 3–5 short questions from recent symptoms and
/// medications (when AI is ready); the person picks which to add. Without AI, simple ideas from the
/// journal plus a way to talk it through with Leafy.
struct AppointmentQuestionSuggester: View {
    var appointment: Appointment
    var onAdd: ([String]) -> Void
    /// Close this sheet and open the assistant.
    var onTalkInstead: () -> Void

    @Environment(LeafyStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var phase: Phase = .idle
    @State private var replyText = ""
    @State private var suggestions: [String] = []
    @State private var chosen: Set<String> = []
    @State private var task: Task<Void, Never>?

    private enum Phase: Equatable { case idle, thinking, done, failed(String), offline }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: LeafySpacing.xl) {
                    intro
                    content
                }
                .padding(LeafySpacing.l)
            }
            .leafyScreenBackground()
            .navigationTitle("Questions to ask")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add() }.disabled(chosen.isEmpty)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !suggestions.isEmpty {
                    Button(chosen.isEmpty ? "Choose questions to add" : "Add \(chosen.count) question\(chosen.count == 1 ? "" : "s")") {
                        add()
                    }
                    .buttonStyle(.leafyPrimary)
                    .disabled(chosen.isEmpty)
                    .padding(.horizontal, LeafySpacing.l)
                    .padding(.bottom, LeafySpacing.s)
                    .background(Color.lfBg.opacity(0.94))
                }
            }
        }
        .onAppear(perform: start)
        .onDisappear { task?.cancel() }
    }

    private var intro: some View {
        HStack(alignment: .top, spacing: LeafySpacing.m) {
            LeafySpriteView(mood: phase == .thinking ? .thinking : .idle, scale: 2)
            Text("Ideas from your recent symptoms and medicines. Pick the ones that matter to you. These aren't medical advice.")
                .font(.lfCallout)
                .foregroundStyle(Color.lfInkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .idle, .thinking:
            if suggestions.isEmpty {
                HStack(spacing: LeafySpacing.m) {
                    ProgressView()
                    Text("Leafy is thinking…").font(.lfCallout).foregroundStyle(Color.lfInkMuted)
                }
                .accessibilityElement(children: .combine)
            }
            suggestionList
        case .done:
            if suggestions.isEmpty {
                Text("Leafy didn't come up with new questions this time.")
                    .font(.lfCallout).foregroundStyle(Color.lfInkMuted)
                talkButton
            } else {
                suggestionList
            }
        case .failed(let message):
            Text(message).font(.lfCallout).foregroundStyle(Color.lfInkMuted)
                .fixedSize(horizontal: false, vertical: true)
            suggestionList
            Button("Try again", action: start).buttonStyle(.leafyGhost)
            talkButton
        case .offline:
            Text("\(AIService.shared.status.message) Here are a few simple ideas to start from, or talk it through with Leafy.")
                .font(.lfCallout).foregroundStyle(Color.lfInkMuted)
                .fixedSize(horizontal: false, vertical: true)
            suggestionList
            talkButton
        }
    }

    private var talkButton: some View {
        Button {
            onTalkInstead()
        } label: {
            Label("Talk it through with Leafy", systemImage: "mic.fill")
        }
        .buttonStyle(.leafyGhost)
    }

    private var suggestionList: some View {
        VStack(spacing: 0) {
            ForEach(suggestions, id: \.self) { question in
                let isChosen = chosen.contains(question)
                Button {
                    if isChosen { chosen.remove(question) } else { chosen.insert(question) }
                } label: {
                    HStack(alignment: .top, spacing: LeafySpacing.m) {
                        Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isChosen ? Color.lfAccent : Color.lfInkFaint)
                            .accessibilityHidden(true)
                        Text(question)
                            .font(.lfBody)
                            .foregroundStyle(Color.lfInk)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(LeafySpacing.l)
                    .frame(minHeight: LeafySpacing.target)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
                .accessibilityHint(isChosen ? "Double-tap to leave it out" : "Double-tap to add it")
                if question != suggestions.last {
                    Divider().overlay(Color.lfHairline).padding(.leading, LeafySpacing.l)
                }
            }
        }
        .background(Color.lfSurface1, in: RoundedRectangle(cornerRadius: LeafyRadius.card, style: .continuous))
        .opacity(suggestions.isEmpty ? 0 : 1)
    }

    private func start() {
        task?.cancel()
        let range = SymptomInsights.window(days: 14, now: Date())
        let symptoms = SymptomInsights.summaries(SymptomInsights.logs(store.symptomLogs, in: range))
        guard AIService.shared.status.isReady else {
            suggestions = AppointmentQuestionIdeas.offline(symptoms: symptoms, medications: store.medications,
                                                           existing: appointment.questions)
            phase = .offline
            return
        }
        phase = .thinking
        replyText = ""
        suggestions = []
        chosen = []
        let prompt = AppointmentQuestionIdeas.prompt(appointment: appointment, symptoms: symptoms, medications: store.medications)
        let existing = appointment.questions
        task = Task { @MainActor in
            do {
                let full = try await AIService.shared.streamChat(
                    system: AppointmentQuestionIdeas.systemPrompt,
                    messages: [AIChatMessage(role: .user, content: prompt)],
                    effort: .low) { delta in
                        replyText += delta
                        // Show complete lines as they arrive.
                        let complete = replyText.components(separatedBy: .newlines).dropLast().joined(separator: "\n")
                        suggestions = AppointmentQuestionIdeas.parse(complete, existing: existing)
                    }
                guard !Task.isCancelled else { return }
                suggestions = AppointmentQuestionIdeas.parse(full.isEmpty ? replyText : full, existing: existing)
                phase = .done
            } catch {
                guard !Task.isCancelled else { return }
                suggestions = AppointmentQuestionIdeas.parse(replyText, existing: existing)
                let message = (error as? LocalizedError)?.errorDescription ?? "Leafy couldn't reach its AI just now."
                phase = .failed(message)
            }
        }
    }

    private func add() {
        let picked = suggestions.filter { chosen.contains($0) }
        guard !picked.isEmpty else { return }
        onAdd(picked)
        dismiss()
    }
}
