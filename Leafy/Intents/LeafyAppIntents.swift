import AppIntents
import Foundation
import LeafyAssistantKit
import LeafyCore

// Siri and Shortcuts. Every `perform()` runs on the main actor, where the store lives.

/// "Talk to Leafy": opens Leafy listening.
struct TalkToLeafyIntent: AppIntent {
    static let title: LocalizedStringResource = "Talk to Leafy"
    static let description: IntentDescription? = IntentDescription("Opens Leafy, ready to listen.")
    static let openAppWhenRun: Bool = true

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.presentAssistant(listen: true)
        return .result()
    }
}

/// "Log a symptom in Leafy": saves a symptom without opening the app.
struct LogSymptomIntent: AppIntent {
    static let title: LocalizedStringResource = "Log a symptom"
    static let description: IntentDescription? = IntentDescription(
        "Adds a symptom and how strong it is (0 to 10) to your Leafy journal.")

    @Parameter(title: "Symptom", requestValueDialog: "What would you like to log?")
    var symptom: String

    @Parameter(title: "Severity", description: "0 is none, 10 is the worst possible.",
               inclusiveRange: (0, 10), requestValueDialog: "How strong is it, from 0 to 10?")
    var severity: Int?

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$symptom) at \(\.$severity) out of 10")
    }

    init() {}

    init(symptom: String, severity: Int?) {
        self.symptom = symptom
        self.severity = severity
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let warning = IntentUrgency.warning(for: symptom)?.spoken
        let parsed = IntentUrgency.severity(fromSymptom: symptom)
        let name = parsed.symptom.isEmpty ? symptom.trimmingCharacters(in: .whitespacesAndNewlines) : parsed.symptom
        guard !name.isEmpty else {
            throw $symptom.needsValueError("What would you like to log?")
        }
        let given = severity ?? parsed.severity
        // Urgent advice can't wait behind a follow-up question, so it is saved and said right away.
        if given == nil && warning == nil {
            throw $severity.needsValueError("How strong is it, from 0 to 10?")
        }
        let value = Severity.clamp(given ?? AssistantToolExecutor.defaultSeverity)
        guard LeafyStore.shared.save(SymptomLog(symptom: name, severity: value, source: .voice)) else {
            let failed = [warning, "I couldn't save that. Please try again."].compactMap { $0 }.joined(separator: " ")
            return .result(dialog: IntentDialog(stringLiteral: failed))
        }
        let dialog = IntentUrgency.logDialog(symptom: name, severity: given.map(Severity.clamp), warning: warning)
        return .result(dialog: IntentDialog(stringLiteral: dialog))
    }
}

/// "I took my medicine in Leafy": logs the open dose of a medication.
struct LogDoseIntent: AppIntent {
    static let title: LocalizedStringResource = "Log a dose"
    static let description: IntentDescription? = IntentDescription("Marks a medication dose as taken in Leafy.")
    /// Names medicines and appointments, so the iPhone has to be unlocked.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Medication", requestValueDialog: "Which medication did you take?")
    var medication: MedicationEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$medication) as taken")
    }

    init() {}

    init(medication: MedicationEntity) {
        self.medication = medication
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = LeafyStore.shared
        // The assistant's own dose rules: nothing not yet due, and never a second one.
        let executor = AssistantToolExecutor(store: store, origin: .router(spoken: true))
        let outcome = executor.logDose(["medicationId": .string(medication.id)])
        WidgetBridge.shared.refreshNow(from: store)
        await LiveActivityController.shared.waitForPendingUpdates()
        await NotificationScheduler.shared.rescheduleNow(store: store)
        return .result(dialog: IntentDialog(stringLiteral: outcome.reply))
    }
}

/// "What's next in Leafy": the next dose, reminder and appointment, spoken.
struct WhatsNextIntent: AppIntent {
    static let title: LocalizedStringResource = "What's next"
    static let description: IntentDescription? = IntentDescription(
        "Tells you your next dose, reminder and appointment.")
    /// Names medicines and appointments, so the iPhone has to be unlocked.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = LeafyStore.shared
        let text = IntentSummary.whatsNext(medications: store.medications, logs: store.doseLogs,
                                           reminders: store.reminders, appointments: store.appointments, now: Date())
        return .result(dialog: IntentDialog(stringLiteral: text))
    }
}

/// "Add a note in Leafy".
struct AddNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Add a note"
    static let description: IntentDescription? = IntentDescription("Saves a note in Leafy.")

    @Parameter(title: "Note", requestValueDialog: "What should the note say?")
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Add note \(\.$text)")
    }

    init() {}

    init(text: String) {
        self.text = text
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            throw $text.needsValueError("What should the note say?")
        }
        let warning = IntentUrgency.warning(for: body)?.spoken
        let saved = LeafyStore.shared.save(Note(title: Note.title(from: body), body: body, source: .voice))
        let reply = saved ? "Saved your note." : "I couldn't save your note. Please try again."
        let dialog = [warning, reply].compactMap { $0 }.joined(separator: " ")
        return .result(dialog: IntentDialog(stringLiteral: dialog))
    }
}
