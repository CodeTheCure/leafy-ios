import Foundation
import LeafyCore
import UserNotifications

/// What a notification response asks Leafy to do. Pure decoding of identifiers and user info, so
/// the routing is testable without a notification center.
enum NotificationResponseAction: Equatable {
    case markDoseTaken(medicationId: String, scheduledFor: Date)
    case snooze
    case reminderDone(reminderId: String)
    case timerDone(reminderId: String)
    case open(AppTab, JournalSection?)
    case none

    static func decode(actionId: String, categoryId: String, userInfo: [AnyHashable: Any],
                       deliveredAt: Date = Date()) -> NotificationResponseAction {
        let kind = userInfo[NotificationIds.Info.kind] as? String
        let recordId = userInfo[NotificationIds.Info.recordId] as? String
        switch actionId {
        case NotificationIds.Action.taken:
            guard let medicationId = userInfo[NotificationIds.Info.medicationId] as? String,
                  let scheduledFor = NotificationScheduler.scheduledDose(userInfo, deliveredAt: deliveredAt)
            else { return .none }
            return .markDoseTaken(medicationId: medicationId, scheduledFor: scheduledFor)
        case NotificationIds.Action.snooze:
            return .snooze
        case NotificationIds.Action.done:
            guard let recordId else { return .none }
            return kind == "timer" ? .timerDone(reminderId: recordId) : .reminderDone(reminderId: recordId)
        case NotificationIds.Action.open, UNNotificationDefaultActionIdentifier:
            switch kind ?? Self.kind(forCategory: categoryId) {
            case "dose": return .open(.journal, .medications)
            case "appointment": return .open(.journal, .appointments)
            case "reminder", "timer": return .open(.notes, nil)
            default: return .open(.today, nil)
            }
        default:
            return .none
        }
    }

    private static func kind(forCategory categoryId: String) -> String {
        switch categoryId {
        case NotificationIds.Category.dose: return "dose"
        case NotificationIds.Category.appointment: return "appointment"
        case NotificationIds.Category.timer: return "timer"
        default: return "reminder"
        }
    }
}

extension NotificationScheduler: UNUserNotificationCenterDelegate {
    /// Banners while Leafy is open, too.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let info = notification.request.content.userInfo
        if (info[NotificationIds.Info.kind] as? String) == "timer",
           let recordId = info[NotificationIds.Info.recordId] as? String {
            Task { @MainActor in LiveActivityController.shared.cancelTimer(id: recordId) }
        }
        // A dose coming due is a moment to move the next-dose Live Activity on.
        Task { @MainActor in LiveActivityController.shared.refreshNextDose(store: LeafyStore.shared) }
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let request = response.notification.request
        let action = NotificationResponseAction.decode(actionId: response.actionIdentifier,
                                                       categoryId: request.content.categoryIdentifier,
                                                       userInfo: request.content.userInfo,
                                                       deliveredAt: response.notification.date)
        let snoozeRequest = action == .snooze
            ? Self.snoozeRequest(for: request, deliveredAt: response.notification.date) : nil
        let identifier = request.identifier
        Task { @MainActor in
            await self.handle(action, identifier: identifier, snoozeRequest: snoozeRequest)
            completionHandler()
        }
    }

    private func handle(_ action: NotificationResponseAction, identifier: String,
                        snoozeRequest: UNNotificationRequest?) async {
        let store = LeafyStore.shared
        switch action {
        case .markDoseTaken(let medicationId, let scheduledFor):
            guard await WidgetBridge.shared.markDoseTaken(in: store, medicationId: medicationId, scheduledFor: scheduledFor)
            else { return }
            removeDelivered(matching: NotificationIds.dose(medicationId: medicationId, scheduledFor: scheduledFor))
            removeDelivered(matching: identifier)
        case .snooze:
            guard let snoozeRequest else { return }
            do {
                try await UNUserNotificationCenter.current().add(snoozeRequest)
            } catch {
                log.error("Could not snooze: \(error.localizedDescription, privacy: .public)")
            }
        case .reminderDone(let reminderId):
            markReminderDone(reminderId, in: store)
            WidgetBridge.shared.refreshNow(from: store)
        case .timerDone(let reminderId):
            guard markReminderDone(reminderId, in: store) else { return }
            LiveActivityController.shared.cancelTimer(id: reminderId)
            WidgetBridge.shared.refreshNow(from: store)
            await LiveActivityController.shared.waitForPendingUpdates()
        case .open(let tab, let section):
            AppModel.shared.selectedTab = tab
            if tab == .notes { AppModel.shared.notesSegment = .reminders }
            if let section { AppModel.shared.journalSection = section }
        case .none:
            break
        }
    }

    /// "Done": one-off reminders and timers become fired; repeating ones roll to their next time. Returns
    /// false, and leaves its snoozes alone, when that could not be saved.
    @discardableResult
    private func markReminderDone(_ reminderId: String, in store: LeafyStore, now: Date = Date()) -> Bool {
        guard let reminder = store.reminders.first(where: { $0.id == reminderId }) else { return store.isAvailable }
        guard store.save(reminder.markedDone(at: now)) else { return false }
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: [NotificationIds.snooze(of: NotificationIds.reminder(reminderId)),
                              NotificationIds.snooze(of: NotificationIds.timer(reminderId))])
        return true
    }

    private func removeDelivered(matching identifier: String) {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [identifier, NotificationIds.snooze(of: identifier)])
        center.removePendingNotificationRequests(withIdentifiers: [NotificationIds.snooze(of: identifier)])
    }

    /// A copy of the notification, ten minutes from now, under a stable snooze identifier.
    nonisolated static func snoozeRequest(for request: UNNotificationRequest, deliveredAt: Date = Date(),
                                          interval: TimeInterval = NotificationPlan.snoozeInterval) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = request.content.title
        content.body = request.content.body
        content.sound = .default
        content.categoryIdentifier = request.content.categoryIdentifier
        content.threadIdentifier = request.content.threadIdentifier
        content.interruptionLevel = .active
        var info = request.content.userInfo
        info[NotificationIds.Info.snoozed] = "true"
        info.removeValue(forKey: NotificationIds.Info.signature)
        // Pin which day's dose this is before the snooze moves the delivery time.
        if info[NotificationPlan.clockKey] != nil,
           let scheduledFor = scheduledDose(request.content.userInfo, deliveredAt: deliveredAt) {
            info[NotificationIds.Info.scheduledFor] = String(LeafyDates.epochMillis(scheduledFor))
        }
        content.userInfo = info
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        return UNNotificationRequest(identifier: NotificationIds.snooze(of: request.identifier), content: content, trigger: trigger)
    }
}
