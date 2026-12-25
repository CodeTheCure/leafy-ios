import ActivityKit
import SwiftUI
import WidgetKit

/// The Lock Screen privacy switch, off until the person turns it on.
struct LockScreenNamesSection: View {
    @AppStorage(LockScreenPrivacy.showNamesKey, store: AppGroup.defaults) private var showsNames = false

    var body: some View {
        Section {
            Toggle("Show names on the Lock Screen", isOn: $showsNames)
                .tint(.lfAccentStrong)
                .frame(minHeight: LeafySpacing.target)
        } footer: {
            Text("When this is off, Lock Screen widgets and Live Activities don't name your medicines, timers, reminders or appointments, or show what you say to Leafy. Widgets you add to the Home Screen or Today View still name them, and so do reminder alerts. To hide those alerts, open the Settings app, then Notifications, then Show Previews.")
        }
        .listRowBackground(Color.lfSurface1)
        .onChange(of: showsNames) { _, _ in redraw() }
    }

    private func redraw() {
        WidgetCenter.shared.reloadAllTimelines()
        Task {
            for activity in Activity<LeafyActivityAttributes>.activities {
                var state = activity.content.state
                state.updatedAt = Date()
                await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate))
            }
        }
    }
}
