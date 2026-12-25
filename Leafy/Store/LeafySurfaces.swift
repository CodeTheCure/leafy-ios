import ActivityKit
import Foundation
import UserNotifications
import WidgetKit

/// Copies of the person's data outside the app's screens: widgets, Live Activities, delivered
/// notifications and files made for sharing. Cleared when that data is removed from this iPhone.
enum LeafySurfaces {
    static func clear() {
        SettingsExport.removeOldExports()
        VisitSummaryPDF.removeOldSummaries()
        try? FileManager.default.removeItem(at: WidgetSnapshotStore.defaultURL)
        try? FileManager.default.removeItem(at: WidgetInbox.defaultURL)
        AppGroup.defaults.removeObject(forKey: WidgetInbox.pendingOpenAssistantKey)
        WidgetCenter.shared.reloadAllTimelines()
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        for activity in Activity<LeafyActivityAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
