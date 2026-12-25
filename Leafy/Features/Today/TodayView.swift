import LeafyCore
import SwiftUI

/// Today: Leafy and a greeting, one big "Talk to Leafy", then only what matters now — next doses,
/// the next appointment with its questions, today's symptoms, reminders, a gentle speech insight.
/// Calm mode keeps just Leafy, the talk button and the single next thing.
struct TodayView: View {
    @Environment(LeafyStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    @State private var undo: MedicationUndo?
    @State private var logCount = 0
    @State private var isLoggingSymptom = false
    @State private var isAddingMedication = false
    @State private var opensAssistantAfterSheet = false
    @State private var editingSymptom: SymptomLog?

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.todayPath) {
            TimelineView(.everyMinute) { context in
                let now = context.date
                let digest = TodayDigest.make(medications: store.medications, doseLogs: store.doseLogs,
                                              symptoms: store.symptomLogs, appointments: store.appointments,
                                              reminders: store.reminders, now: now)
                ScrollView {
                    VStack(alignment: .leading, spacing: LeafySpacing.xl) {
                        TodayHeader(digest: digest, name: store.displayName)
                        talkActions
                        if settings.calmMode {
                            calmContent(digest)
                        } else {
                            fullContent(digest)
                        }
                    }
                    .padding(.horizontal, LeafySpacing.l)
                    .padding(.top, LeafySpacing.s)
                    .padding(.bottom, LeafySpacing.xxl)
                    .animation(LeafyMotion.reduced, value: settings.calmMode)
                }
                .refreshable { await SyncService.shared.syncNow() }
            }
            .leafyScreenBackground()
            .navigationTitle("Today")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { TalkToLeafyToolbarItem() }
            .journalDestinations()
            .safeAreaInset(edge: .bottom) {
                if let undo {
                    MedicationUndoBanner(undo: undo, onUndo: {
                        self.undo = MedicationDoseActions.undo(undo, store: store)
                    }, onDismiss: { self.undo = nil })
                }
            }
        }
        .sheet(isPresented: $isLoggingSymptom, onDismiss: openAssistantIfAsked) {
            SymptomLogSheet(onSayIt: {
                opensAssistantAfterSheet = true
                isLoggingSymptom = false
            })
            .leafySheetRoot()
        }
        .sheet(item: $editingSymptom) { log in
            SymptomLogSheet(existing: log).leafySheetRoot()
        }
        .sheet(isPresented: $isAddingMedication) {
            MedicationEditor(medication: nil).leafySheetRoot()
        }
        .leafyHaptic(logCount)
        .onChange(of: undo) { _, newValue in if newValue != nil { logCount += 1 } }
        .onDisappear { undo = nil }
    }

    // MARK: Talk

    private var talkActions: some View {
        VStack(spacing: LeafySpacing.s) {
            Button {
                model.presentAssistant(listen: true)
            } label: {
                Label("Talk to Leafy", systemImage: "mic.fill")
                    .font(.title3.weight(.semibold))
                    .frame(minHeight: 56)
            }
            .buttonStyle(.leafyPrimary)
            .accessibilityHint("Leafy listens. Say things like “log a headache” or “what's next”.")

            Button {
                model.presentAssistant(listen: false)
            } label: {
                Label("Type instead", systemImage: "keyboard")
                    .font(.lfCallout.weight(.medium))
                    .foregroundStyle(Color.lfInkMuted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: LeafySpacing.target)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Calm mode

    private func calmContent(_ digest: TodayDigest) -> some View {
        TodayNextThingCard(digest: digest, onLogDose: { dose in logDose(dose, status: .taken) },
                           onReminderDone: markDone)
    }

    // MARK: Full

    @ViewBuilder private func fullContent(_ digest: TodayDigest) -> some View {
        if digest.isBrandNew {
            LeafyCard {
                EmptyStateView(pose: "sprouting",
                               message: "Your day will gather here. Start with a medicine you take, and Leafy will keep track.",
                               actionTitle: "Add your first medication") { isAddingMedication = true }
            }
        } else {
            if digest.hasMedications {
                TodayDosesCard(digest: digest, onLog: logDose)
            }
            if let appointment = digest.nextAppointment {
                TodayAppointmentCard(appointment: appointment, now: digest.now)
            }
            TodaySymptomsCard(symptoms: digest.todaysSymptoms, onLog: { isLoggingSymptom = true },
                              onEdit: { editingSymptom = $0 })
            if !digest.reminders.isEmpty {
                TodayRemindersCard(reminders: digest.reminders, now: digest.now, onDone: markDone)
            }
            if !digest.hasMedications {
                Button {
                    isAddingMedication = true
                } label: {
                    Label("Add a medication", systemImage: "pills")
                }
                .buttonStyle(.leafyGhost)
            }
        }
        if let insight = SpeechMetrics.gentleInsight(history: store.history, now: digest.now) {
            TodayInsightCard(text: insight)
        }
    }

    // MARK: Actions

    private func logDose(_ dose: ScheduledDose, status: DoseStatus) {
        undo = MedicationDoseActions.log(dose, status: status, store: store)
    }

    private func markDone(_ reminder: Reminder) {
        guard store.save(reminder.markedDone(at: Date())) else { return }
        UIAccessibility.post(notification: .announcement, argument: "\(reminder.text), done.")
        logCount += 1
    }

    private func openAssistantIfAsked() {
        guard opensAssistantAfterSheet else { return }
        opensAssistantAfterSheet = false
        model.presentAssistant(listen: true)
    }
}

#Preview("Today") {
    let store = LeafyStore(inMemory: true)
    SampleData.seed(store)
    return TodayView()
        .environment(store)
        .environment(AppModel.shared)
        .environment(AppSettings.shared)
        .preferredColorScheme(.dark)
}

#Preview("Today — brand new") {
    TodayView()
        .environment(LeafyStore(inMemory: true))
        .environment(AppModel.shared)
        .environment(AppSettings.shared)
        .preferredColorScheme(.dark)
}
