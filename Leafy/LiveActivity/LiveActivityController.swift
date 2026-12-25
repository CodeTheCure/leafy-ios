import ActivityKit
import Foundation
import LeafyCore
import OSLog

/// Starts, updates and ends Leafy's Live Activities (Dynamic Island + Lock Screen): the assistant
/// while it listens / thinks / works / speaks, timers, and the next dose when one is due within the
/// hour. Never throws to callers; problems are logged and the app carries on.
@MainActor
final class LiveActivityController {
    static let shared = LiveActivityController()

    enum AssistantPhase: String, Codable, Hashable, Sendable {
        case listening, thinking, working, speaking, done, error
    }

    typealias Attributes = LeafyActivityAttributes
    typealias State = LeafyActivityAttributes.ContentState

    /// The assistant activity lingers this long after Leafy finishes.
    static let assistantLinger: TimeInterval = 6
    /// An assistant activity with no news for this long shows as stale.
    static let assistantStaleAfter: TimeInterval = 2 * 60
    /// A finished timer stays on the Lock Screen this long.
    static let timerLinger: TimeInterval = 10 * 60
    /// Next-dose activity appears this long before the dose.
    static let doseLead: TimeInterval = 60 * 60
    /// Transcript-only changes are coalesced to at most one update per this interval.
    static let detailThrottle: TimeInterval = 0.5

    private let log = Logger(subsystem: "org.codethecure.leafy", category: "live-activity")
    private var assistant: Activity<Attributes>?
    private var timers: [String: Activity<Attributes>] = [:]
    private var timerEndTasks: [String: Task<Void, Never>] = [:]
    private var dose: Activity<Attributes>?
    private var restored = false
    private var doseRefresh: Task<Void, Never>?
    private var lastAssistantState: State?
    private var pendingAssistantState: State?
    private var assistantFlush: Task<Void, Never>?
    private var lastAssistantPush = Date.distantPast

    private var activitiesEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    // MARK: - Assistant

    /// Starts or updates the assistant activity. `headline` is short ("Listening…"); `detail` is
    /// what Leafy heard or is doing.
    func updateAssistant(phase: AssistantPhase, headline: String, detail: String) {
        restoreIfNeeded()
        let sharedPhase = Self.sharedPhase(phase)
        let state = State(kind: .assistant, phase: sharedPhase,
                          headline: headline.isEmpty ? sharedPhase.title : headline,
                          detail: detail, pose: sharedPhase.pose)
        if phase == .done || phase == .error {
            endAssistant(with: state, linger: Self.assistantLinger)
            return
        }
        // Same phase, only the transcript moved on: throttle.
        if let last = lastAssistantState, last.phase == state.phase, last.headline == state.headline {
            guard last.detail != state.detail else { return }
            scheduleAssistant(state)
            return
        }
        pushAssistant(state)
    }

    /// Ends the assistant activity, optionally showing a final line briefly.
    func endAssistant(finalText: String?) {
        restoreIfNeeded()
        guard let finalText, !finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            endAssistant(with: nil, linger: 0)
            return
        }
        let state = State(kind: .assistant, phase: .done, headline: Attributes.Phase.done.title,
                          detail: finalText, pose: Attributes.Phase.done.pose)
        endAssistant(with: state, linger: Self.assistantLinger)
    }

    private func scheduleAssistant(_ state: State) {
        pendingAssistantState = state
        guard assistantFlush == nil else { return }
        let wait = max(0, Self.detailThrottle - Date().timeIntervalSince(lastAssistantPush))
        assistantFlush = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.assistantFlush = nil
            if let pending = self.pendingAssistantState {
                self.pushAssistant(pending)
            }
        }
    }

    private func pushAssistant(_ state: State) {
        assistantFlush?.cancel()
        assistantFlush = nil
        pendingAssistantState = nil
        lastAssistantState = state
        lastAssistantPush = Date()
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(Self.assistantStaleAfter))
        if let assistant, Self.isLive(assistant) {
            track { await assistant.update(content) }
            return
        }
        assistant = request(key: Attributes.assistantKey, content: content)
    }

    private func endAssistant(with state: State?, linger: TimeInterval) {
        assistantFlush?.cancel()
        assistantFlush = nil
        pendingAssistantState = nil
        lastAssistantState = nil
        guard let activity = assistant else { return }
        assistant = nil
        let content = state.map { ActivityContent(state: $0, staleDate: nil) }
        let policy: ActivityUIDismissalPolicy = linger > 0 ? .after(Date().addingTimeInterval(linger)) : .immediate
        track { await activity.end(content, dismissalPolicy: policy) }
    }

    static func sharedPhase(_ phase: AssistantPhase) -> Attributes.Phase {
        switch phase {
        case .listening: return .listening
        case .thinking: return .thinking
        case .working: return .working
        case .speaking: return .speaking
        case .done: return .done
        case .error: return .error
        }
    }

    // MARK: - Timers

    /// Countdown in the Dynamic Island for a timer.
    func startTimer(id: String, label: String, endsAt: Date) {
        restoreIfNeeded()
        let now = Date()
        guard endsAt > now else { return }
        let title = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let state = State(kind: .timer, headline: title.isEmpty ? "Timer" : title,
                          detail: "Ends at \(endsAt.formatted(date: .omitted, time: .shortened))",
                          pose: "coffee", timerStart: now, timerEnd: endsAt)
        let content = ActivityContent(state: state, staleDate: endsAt)
        if let existing = timers[id], Self.isLive(existing) {
            track { await existing.update(content) }
        } else if let activity = request(key: Attributes.timerKey(id), content: content) {
            timers[id] = activity
        }
        scheduleTimerEnd(id: id, endsAt: endsAt)
    }

    func cancelTimer(id: String) {
        restoreIfNeeded()
        timerEndTasks.removeValue(forKey: id)?.cancel()
        timers.removeValue(forKey: id)
        // Also the ones already showing "Time's up".
        for activity in Activity<Attributes>.activities where activity.attributes.key == Attributes.timerKey(id) {
            track { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// Countdowns whose timer was deleted, or finished or cancelled before its time. One that simply
    /// ran out keeps showing "Time's up".
    static func timersToCancel(_ ends: [String: Date], reminders: [Reminder], now: Date) -> [String] {
        ends.filter { id, end in
            guard let reminder = reminders.first(where: { $0.id == id }) else { return true }
            return !reminder.isPending && end > now
        }.keys.sorted()
    }

    private func cancelOrphanedTimers(store: LeafyStore, now: Date) {
        // A store that can't be read looks empty; don't take that to mean everything was deleted.
        guard store.isAvailable else { return }
        let ends = timers.compactMapValues { $0.content.state.timerEnd }
        Self.timersToCancel(ends, reminders: store.reminders, now: now).forEach(cancelTimer)
    }

    private func scheduleTimerEnd(id: String, endsAt: Date) {
        timerEndTasks.removeValue(forKey: id)?.cancel()
        timerEndTasks[id] = Task { [weak self] in
            let wait = max(0, endsAt.timeIntervalSinceNow)
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.finishTimer(id: id)
        }
    }

    /// Shows "Time's up" and lets the activity leave the Lock Screen a little later.
    private func finishTimer(id: String) {
        timerEndTasks.removeValue(forKey: id)
        guard let activity = timers.removeValue(forKey: id) else { return }
        var state = activity.content.state
        state.detail = "Time's up"
        state.pose = "bloom"
        state.updatedAt = Date()
        let content = ActivityContent(state: state, staleDate: nil)
        track { await activity.end(content, dismissalPolicy: .after(Date().addingTimeInterval(Self.timerLinger))) }
    }

    /// Ends timers whose time passed while the app was suspended.
    private func sweepFinishedTimers(now: Date = Date()) {
        let finished = timers.filter { _, activity in
            guard let end = activity.content.state.timerEnd else { return false }
            return end <= now
        }
        finished.keys.forEach(finishTimer)
    }

    // MARK: - Next dose

    /// Shows (or clears) the next-dose activity from the store.
    func refreshNextDose(store: LeafyStore) {
        restoreIfNeeded()
        let now = Date()
        cancelOrphanedTimers(store: store, now: now)
        sweepFinishedTimers()
        guard let next = Self.doseToShow(medications: store.medications, logs: store.doseLogs, now: now) else {
            endDose()
            return
        }
        let medication = store.medications.first { $0.id == next.medicationId }
        let name = [next.medicationName, next.dose].filter { !$0.isEmpty }.joined(separator: " ")
        let state = State(kind: .dose, headline: name, detail: medication?.instructions ?? "",
                          pose: "notification", medicationId: next.medicationId, doseName: name,
                          doseTime: next.scheduledFor)
        let content = ActivityContent(state: state, staleDate: next.scheduledFor.addingTimeInterval(DoseSchedule.graceAfter),
                                      relevanceScore: 50)
        scheduleDoseRefresh(after: next.scheduledFor.addingTimeInterval(DoseSchedule.graceAfter), store: store)
        if let dose, Self.isLive(dose) {
            let current = dose.content.state
            guard current.medicationId != state.medicationId || current.doseTime != state.doseTime
                    || current.detail != state.detail else { return }
            track { await dose.update(content) }
            return
        }
        dose = request(key: Attributes.doseKey, content: content)
    }

    /// The open dose due within the hour (or already due and not yet logged), if any.
    static func doseToShow(medications: [Medication], logs: [DoseLog], now: Date,
                           calendar: Calendar = .current) -> ScheduledDose? {
        guard let next = DoseSchedule.next(from: now, medications: medications, logs: logs, calendar: calendar),
              next.state == .due,
              next.scheduledFor.timeIntervalSince(now) <= doseLead else { return nil }
        return next
    }

    /// Moves on (or ends) once this dose is no longer "due", while the app is running.
    private func scheduleDoseRefresh(after date: Date, store: LeafyStore) {
        doseRefresh?.cancel()
        doseRefresh = Task { [weak self] in
            let wait = max(1, date.timeIntervalSinceNow + 1)
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.refreshNextDose(store: store)
        }
    }

    private func endDose() {
        doseRefresh?.cancel()
        guard let activity = dose else { return }
        dose = nil
        track { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    // MARK: - Plumbing

    /// A stale activity is still on screen and still takes updates.
    private static func isLive(_ activity: Activity<Attributes>) -> Bool {
        activity.activityState == .active || activity.activityState == .stale
    }

    /// ActivityKit updates and ends still running; each removes itself when done.
    private var inFlight: [UUID: Task<Void, Never>] = [:]

    /// Runs an ActivityKit update/end, remembered so callers can wait for it.
    private func track(_ work: @escaping @Sendable () async -> Void) {
        let id = UUID()
        inFlight[id] = Task { [weak self] in
            await work()
            self?.inFlight[id] = nil
        }
    }

    /// Waits for pending updates and ends (used before the app may be suspended).
    func waitForPendingUpdates() async {
        for task in Array(inFlight.values) { await task.value }
    }

    private func request(key: String, content: ActivityContent<State>) -> Activity<Attributes>? {
        guard activitiesEnabled else { return nil }
        do {
            return try Activity<Attributes>.request(attributes: Attributes(key: key), content: content, pushType: nil)
        } catch {
            log.error("Live Activity \(key, privacy: .public) not started: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Re-attaches to activities that outlived a previous launch, ending duplicates.
    private func restoreIfNeeded() {
        guard !restored else { return }
        restored = true
        for activity in Activity<Attributes>.activities where Self.isLive(activity) {
            let key = activity.attributes.key
            if key == Attributes.assistantKey {
                // An assistant session can't survive a relaunch.
                track { await activity.end(nil, dismissalPolicy: .immediate) }
            } else if key == Attributes.doseKey, dose == nil {
                dose = activity
            } else if key.hasPrefix("timer:"), let end = activity.content.state.timerEnd {
                let id = String(key.dropFirst("timer:".count))
                timers[id] = activity
                scheduleTimerEnd(id: id, endsAt: end)
            } else {
                track { await activity.end(nil, dismissalPolicy: .immediate) }
            }
        }
    }
}
