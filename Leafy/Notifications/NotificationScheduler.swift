import Foundation
import LeafyCore
import OSLog
import UserNotifications

/// Local notifications for reminders, timers, doses and appointment nudges, with actions
/// (Taken / Snooze 10 min / Done). Rebuilt from the store whenever schedule-relevant data changes;
/// rapid changes are coalesced. Also wires the App Intent hooks at launch.
@MainActor
final class NotificationScheduler: NSObject {
    static let shared = NotificationScheduler()

    /// Store changes often arrive in bursts (sync, saveAll); wait this long before rebuilding.
    static let coalesceDelay: TimeInterval = 0.4

    let log = Logger(subsystem: "org.codethecure.leafy", category: "notifications")
    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }
    private var configured = false
    private var pendingReschedule: Task<Void, Never>?
    private var lastPass: Task<Void, Never>?

    /// Sets the notification delegate and action categories. Called at launch.
    func configure() {
        guard !configured else { return }
        configured = true
        center.delegate = self
        center.setNotificationCategories(Self.categories)
        IntentBridge.openAssistant = { listen in
            AppModel.shared.presentAssistant(listen: listen)
        }
        observeTimeZone()
        IntentBridge.markDoseTaken = { medicationId, scheduledFor in
            await WidgetBridge.shared.markDoseTaken(in: LeafyStore.shared, medicationId: medicationId, scheduledFor: scheduledFor)
        }
    }

    /// Doses follow the local clock, so a new time zone changes what is due and what to remind about.
    private func observeTimeZone() {
        NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { _ in
            Task { @MainActor in
                NotificationScheduler.shared.reschedule(store: LeafyStore.shared)
                WidgetBridge.shared.refresh(from: LeafyStore.shared)
            }
        }
    }

    /// Asks for permission (onboarding). Returns whether alerts are allowed.
    func requestAuthorization() async -> Bool {
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            if granted { reschedule(store: LeafyStore.shared) }
            return granted
        } catch {
            log.error("Notification permission request failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// For the assistant, the first time something needs an alert: asks if iOS hasn't yet, and says
    /// whether Leafy can notify at all.
    func ensureAuthorization() async -> Bool {
        switch await authorizationStatus() {
        case .authorized, .provisional, .ephemeral: return true
        case .notDetermined: return await requestAuthorization()
        default: return false
        }
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    /// Rebuilds pending notifications from the store (reminders, doses, appointments).
    func reschedule(store: LeafyStore) {
        pendingReschedule?.cancel()
        pendingReschedule = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.coalesceDelay * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            await self.applyInTurn(store: store)
        }
    }

    /// Rebuilds at once and returns when it is done, for work iOS may suspend right afterwards
    /// ("Taken" from a widget, a notification or Siri must cancel today's reminder).
    func rescheduleNow(store: LeafyStore) async {
        pendingReschedule?.cancel()
        await applyInTurn(store: store)
    }

    /// One pass at a time, so an older plan can't put back what a newer one removed.
    private func applyInTurn(store: LeafyStore) async {
        let previous = lastPass
        let pass = Task { [weak self] in
            await previous?.value
            await self?.apply(store: store)
        }
        lastPass = pass
        await pass.value
    }

    // MARK: - Applying the plan

    private func apply(store: LeafyStore, now: Date = Date()) async {
        // Data that can't be opened yet (the iPhone just restarted) looks empty: keep what is planned.
        guard store.isAvailable else { return }
        markExpiredReminders(store: store, now: now)
        let plan = NotificationPlan.build(reminders: store.reminders, medications: store.medications,
                                          doseLogs: store.doseLogs, appointments: store.appointments, now: now)
        let settings = await center.notificationSettings()
        let allowed = [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
        let pending = await center.pendingNotificationRequests()
        let pendingSignatures = Dictionary(
            pending.map { ($0.identifier, $0.content.userInfo[NotificationIds.Info.signature] as? String ?? "") },
            uniquingKeysWith: { first, _ in first })

        let planned = Set(plan.map(\.id))
        let stale = pending.map(\.identifier).filter { id in
            id.hasPrefix(NotificationIds.prefix) && !id.hasPrefix(NotificationIds.snoozePrefix) && !planned.contains(id)
        }
        let staleSnoozes = pending.filter { isObsoleteSnooze($0, store: store) }.map(\.identifier)
        center.removePendingNotificationRequests(withIdentifiers: stale + staleSnoozes)
        await removeLoggedDoses(store: store)

        guard allowed else { return }
        for item in plan where pendingSignatures[item.id] != item.signature {
            do {
                try await center.add(Self.request(for: item))
            } catch {
                log.error("Could not schedule \(item.kind.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Clears delivered reminders for doses that have been logged since.
    private func removeLoggedDoses(store: LeafyStore) async {
        let logged = await center.deliveredNotifications().filter { delivered in
            let info = delivered.request.content.userInfo
            guard let medicationId = info[NotificationIds.Info.medicationId] as? String,
                  let scheduledFor = Self.scheduledDose(info, deliveredAt: delivered.date) else { return false }
            return WidgetBridge.hasLog(in: store, medicationId: medicationId, scheduledFor: scheduledFor)
        }
        center.removeDeliveredNotifications(withIdentifiers: logged.map(\.request.identifier))
    }

    /// Time zones are whole quarters of an hour apart.
    nonisolated private static let zoneStep: TimeInterval = 15 * 60

    /// The dose a notification is about. A repeating one only knows its time of day, so it means the
    /// latest such time at or before it was delivered, or the minute it was delivered when the time zone
    /// has changed since.
    nonisolated static func scheduledDose(_ info: [AnyHashable: Any], deliveredAt: Date,
                                          calendar: Calendar = .current) -> Date? {
        if let exact = date(fromMillis: info[NotificationIds.Info.scheduledFor]) { return exact }
        guard let text = info[NotificationPlan.clockKey] as? String, let clock = LeafyDates.clock(text) else { return nil }
        guard let latest = calendar.nextDate(after: deliveredAt.addingTimeInterval(60),
                                             matching: DateComponents(hour: clock.hour, minute: clock.minute, second: 0),
                                             matchingPolicy: .nextTime, direction: .backward) else { return nil }
        let delay = deliveredAt.timeIntervalSince(latest)
        let pastStep = delay.truncatingRemainder(dividingBy: zoneStep)
        let wasOnTimeElsewhere = delay >= zoneStep && pastStep < 60
        return wasOnTimeElsewhere ? deliveredAt.addingTimeInterval(-pastStep) : latest
    }

    /// One-off reminders whose time passed are marked fired (daily ones keep going).
    private func markExpiredReminders(store: LeafyStore, now: Date) {
        let expired = NotificationPlan.expiredReminders(store.reminders, now: now).map { reminder -> Reminder in
            var fired = reminder
            fired.status = .fired
            fired.firedAt = reminder.dueAt
            return fired
        }
        guard !expired.isEmpty else { return }
        store.saveAll(expired)
    }

    /// Snoozed doses that were logged since or whose medicine was stopped or deleted, and snoozed
    /// reminders that were deleted or cancelled.
    func isObsoleteSnooze(_ request: UNNotificationRequest, store: LeafyStore) -> Bool {
        guard request.identifier.hasPrefix(NotificationIds.snoozePrefix) else { return false }
        let info = request.content.userInfo
        if let medicationId = info[NotificationIds.Info.medicationId] as? String,
           let scheduledFor = Self.date(fromMillis: info[NotificationIds.Info.scheduledFor]) {
            return !store.activeMedications.contains { $0.id == medicationId }
                || WidgetBridge.hasLog(in: store, medicationId: medicationId, scheduledFor: scheduledFor)
        }
        if let recordId = info[NotificationIds.Info.recordId] as? String,
           (info[NotificationIds.Info.kind] as? String) != "appointment" {
            guard let reminder = store.reminders.first(where: { $0.id == recordId }) else { return true }
            return reminder.status == .cancelled
        }
        return false
    }

    nonisolated static func request(for item: PlannedNotification, calendar: Calendar = .current) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = item.title
        content.body = item.body
        content.sound = .default
        content.categoryIdentifier = item.categoryId
        content.threadIdentifier = item.threadId
        // `.timeSensitive` would need the time-sensitive entitlement; `.active` is the calm default.
        content.interruptionLevel = .active
        var info: [String: Any] = item.userInfo
        info[NotificationIds.Info.signature] = item.signature
        content.userInfo = info
        let fields: Set<Calendar.Component>
        switch item.repeats {
        case .daily: fields = [.hour, .minute]
        case .weekly: fields = [.weekday, .hour, .minute]
        case .none: fields = [.year, .month, .day, .hour, .minute, .second]
        }
        var components = calendar.dateComponents(fields, from: item.fireDate)
        if item.isFixedMoment { components.timeZone = calendar.timeZone }
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: item.repeats != .none)
        return UNNotificationRequest(identifier: item.id, content: content, trigger: trigger)
    }

    nonisolated static func date(fromMillis value: Any?) -> Date? {
        if let text = value as? String, let millis = Int64(text) { return LeafyDates.fromEpochMillis(millis) }
        if let number = value as? NSNumber { return LeafyDates.fromEpochMillis(number.int64Value) }
        return nil
    }

    // MARK: - Categories

    nonisolated static var categories: Set<UNNotificationCategory> {
        let taken = UNNotificationAction(identifier: NotificationIds.Action.taken, title: "Taken",
                                         options: [], icon: UNNotificationActionIcon(systemImageName: "checkmark"))
        let snooze = UNNotificationAction(identifier: NotificationIds.Action.snooze, title: "Snooze 10 min",
                                          options: [], icon: UNNotificationActionIcon(systemImageName: "clock.arrow.circlepath"))
        let done = UNNotificationAction(identifier: NotificationIds.Action.done, title: "Done",
                                        options: [], icon: UNNotificationActionIcon(systemImageName: "checkmark.circle"))
        let open = UNNotificationAction(identifier: NotificationIds.Action.open, title: "Open",
                                        options: [.foreground], icon: UNNotificationActionIcon(systemImageName: "calendar"))
        // Shown instead of the text when the person hides previews on a locked iPhone.
        func category(_ id: String, _ actions: [UNNotificationAction], hidden: String) -> UNNotificationCategory {
            UNNotificationCategory(identifier: id, actions: actions, intentIdentifiers: [],
                                   hiddenPreviewsBodyPlaceholder: hidden, options: [])
        }
        return [
            category(NotificationIds.Category.dose, [taken, snooze], hidden: "Time for your medicine"),
            category(NotificationIds.Category.reminder, [done, snooze], hidden: "Reminder"),
            category(NotificationIds.Category.timer, [done], hidden: "Reminder"),
            category(NotificationIds.Category.appointment, [open], hidden: "Upcoming visit"),
        ]
    }
}
