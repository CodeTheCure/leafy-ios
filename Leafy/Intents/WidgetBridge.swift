import Foundation
import LeafyCore
import OSLog
import WidgetKit

/// Writes the widget snapshot to the App Group and applies actions queued by widgets (e.g. "Taken"
/// on the next-dose widget). Refreshes are coalesced: the store changes often, the file is
/// rewritten (and timelines reloaded) only when what the widgets show actually changed.
@MainActor
final class WidgetBridge {
    static let shared = WidgetBridge()

    /// Store changes arrive in bursts; wait this long before rebuilding.
    static let coalesceDelay: TimeInterval = 0.5

    private let log = Logger(subsystem: "org.codethecure.leafy", category: "widgets")
    private var pendingRefresh: Task<Void, Never>?
    private var lastWritten: WidgetSnapshot?
    private var lastMedicationNames: [String] = []
    private var pendingOpenCheck: Task<Void, Never>?
    /// Second look for a cold-launch "open the assistant" request.
    static let openRecheckDelay: TimeInterval = 1.5
    /// Queued actions for medications this device hasn't synced yet are kept this long.
    static let unknownMedicationGrace: TimeInterval = 2 * 24 * 60 * 60

    /// Writes a fresh snapshot for the widgets and asks WidgetKit to reload timelines.
    func refresh(from store: LeafyStore) {
        pendingRefresh?.cancel()
        pendingRefresh = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.coalesceDelay * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.refreshNow(from: store)
        }
    }

    /// Immediate, uncoalesced refresh (tests and the inbox path).
    func refreshNow(from store: LeafyStore, now: Date = Date()) {
        // Data that can't be opened yet looks empty; the widgets keep what they last showed.
        guard store.isAvailable else { return }
        var snapshot = Self.snapshot(from: store, sleepAtNight: AppSettings.shared.leafySleepsAtNight, now: now)
        // Keep "Taken" taps the app hasn't ingested yet, so the widget doesn't flip back.
        for action in WidgetInbox.pending() where action.kind == .markDoseTaken {
            snapshot = snapshot.markingTaken(medicationId: action.medicationId, scheduledFor: action.scheduledFor, now: now)
        }
        if let lastWritten, lastWritten.hasSameContent(as: snapshot) {
            // Nothing visible changed; the widget's own timeline already covers time passing.
        } else if WidgetSnapshotStore.write(snapshot) {
            lastWritten = snapshot
            WidgetCenter.shared.reloadAllTimelines()
        } else {
            log.error("Widget snapshot not written")
        }
        LiveActivityController.shared.refreshNextDose(store: store)
        updateShortcutParametersIfNeeded(store: store)
    }

    static func snapshot(from store: LeafyStore, sleepAtNight: Bool, now: Date = Date(),
                         calendar: Calendar = .current) -> WidgetSnapshot {
        WidgetSnapshot.make(name: store.displayName, medications: store.medications, doseLogs: store.doseLogs,
                            reminders: store.reminders, appointments: store.appointments,
                            symptomLogs: store.symptoms(since: calendar.startOfDay(for: now).addingTimeInterval(-24 * 60 * 60)),
                            sleepAtNight: sleepAtNight, now: now, calendar: calendar)
    }

    /// Applies actions the widgets queued while the app wasn't running, and opens the assistant if
    /// a widget or control asked for it on a cold launch.
    func ingestInbox(into store: LeafyStore) {
        ingestDoseActions(into: store)
        presentAssistantIfRequested()
        // On a cold launch the widget's intent can land a moment after the app becomes active.
        pendingOpenCheck?.cancel()
        pendingOpenCheck = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.openRecheckDelay * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.presentAssistantIfRequested()
        }
    }

    private func ingestDoseActions(into store: LeafyStore) {
        let result = applyInbox(WidgetInbox.pending(), into: store)
        WidgetInbox.remove(ids: result.handledIds)
        guard result.created > 0 else { return }
        AppModel.shared.show(result.created == 1 ? "Logged the dose you marked on the widget."
                                                 : "Logged \(result.created) doses you marked on the widget.", kind: .success)
    }

    private func presentAssistantIfRequested() {
        guard WidgetInbox.consumeOpenAssistantRequest() else { return }
        AppModel.shared.presentAssistant(listen: true)
    }

    struct InboxResult: Equatable {
        /// Dose logs created.
        var created = 0
        /// Actions that are finished with (logged now or already logged) and can leave the inbox.
        var handledIds: Set<String> = []
    }

    /// Applies queued actions against the store. Idempotent by store state: a dose that is already
    /// logged is not logged again, so a re-delivered action (e.g. after a crash before the inbox
    /// was cleared) is harmless, while a dose that was un-logged since can be marked again. Actions
    /// for a medication this device doesn't know yet (sync still catching up) stay queued for up
    /// to `unknownMedicationGrace`.
    func applyInbox(_ actions: [WidgetInboxAction], into store: LeafyStore, now: Date = Date()) -> InboxResult {
        var result = InboxResult()
        for action in actions {
            switch action.kind {
            case .markDoseTaken:
                let known = store.medications.contains { $0.id == action.medicationId }
                guard known else {
                    if now.timeIntervalSince(action.createdAt) > Self.unknownMedicationGrace {
                        result.handledIds.insert(action.id)
                    }
                    continue
                }
                if logDoseOnce(into: store, medicationId: action.medicationId, scheduledFor: action.scheduledFor,
                               at: action.createdAt) {
                    result.created += 1
                }
                // A failed save keeps the tap, so it is tried again instead of being lost.
                if Self.hasLog(in: store, medicationId: action.medicationId, scheduledFor: action.scheduledFor) {
                    result.handledIds.insert(action.id)
                }
            }
        }
        return result
    }

    /// Logs a scheduled dose as taken unless it is already logged (widget, notification and Live
    /// Activity can all say "Taken" for the same dose). Returns whether a log was created.
    @discardableResult
    func logDoseOnce(into store: LeafyStore, medicationId: String, scheduledFor: Date, at date: Date = Date()) -> Bool {
        guard store.medications.contains(where: { $0.id == medicationId }) else {
            log.error("Dose for an unknown medication ignored")
            return false
        }
        guard !Self.hasLog(in: store, medicationId: medicationId, scheduledFor: scheduledFor) else { return false }
        return store.logDose(medicationId: medicationId, scheduledFor: scheduledFor, at: date) != nil
    }

    /// "Taken" from a notification, widget, Live Activity or Siri while the app runs (possibly in
    /// the background): log once, then update widgets, the Live Activity and today's reminder now, and
    /// wait for them before the app may be suspended. A dose that can't be saved is queued like a widget's,
    /// and logged when Leafy next opens. Returns false only when it could not even be queued.
    @discardableResult
    func markDoseTaken(in store: LeafyStore, medicationId: String, scheduledFor: Date, at date: Date = Date()) async -> Bool {
        logDoseOnce(into: store, medicationId: medicationId, scheduledFor: scheduledFor, at: date)
        var isKept = Self.hasLog(in: store, medicationId: medicationId, scheduledFor: scheduledFor)
        if !isKept {
            let action = WidgetInboxAction.markDoseTaken(medicationId: medicationId, scheduledFor: scheduledFor, at: date)
            WidgetInbox.append(action)
            isKept = WidgetInbox.pending().contains { $0.id == action.id }
        }
        pendingRefresh?.cancel()
        if store.isAvailable {
            refreshNow(from: store)
        } else if WidgetSnapshotStore.markDoseTaken(medicationId: medicationId, scheduledFor: scheduledFor, now: date) != nil {
            WidgetCenter.shared.reloadAllTimelines()
        }
        await LiveActivityController.shared.waitForPendingUpdates()
        await NotificationScheduler.shared.rescheduleNow(store: store)
        return isKept
    }

    /// Whether Leafy already counts this dose as logged, by the same rules Today shows.
    static func hasLog(in store: LeafyStore, medicationId: String, scheduledFor: Date,
                       calendar: Calendar = .current) -> Bool {
        guard let medication = store.medications.first(where: { $0.id == medicationId }) else { return false }
        return DoseSchedule.isLogged(medication, scheduledFor: scheduledFor, logs: store.doseLogs, calendar: calendar)
    }

    /// Siri's "I took my <medication>" phrases list medication names; refresh them when names change.
    private func updateShortcutParametersIfNeeded(store: LeafyStore) {
        let names = store.activeMedications.map(\.name).sorted()
        guard names != lastMedicationNames else { return }
        lastMedicationNames = names
        LeafyShortcuts.updateAppShortcutParameters()
    }
}
