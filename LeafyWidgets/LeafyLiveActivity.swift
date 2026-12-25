import ActivityKit
import SwiftUI
import WidgetKit

struct LeafyLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LeafyActivityAttributes.self) { context in
            LiveActivityLockScreenView(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(LiveActivityPalette.background.opacity(0.88))
                .activitySystemActionForegroundColor(LiveActivityPalette.ink)
                .widgetURL(LiveActivityLinks.url(for: context.state))
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LeafyPixelImage(pose: state.pose, scale: 2)
                        .padding(.leading, 4)
                        .accessibilityHidden(true)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    LiveActivityTrailing(state: state, isStale: context.isStale, expanded: true)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    LiveActivityHeadline(state: state, isStale: context.isStale)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    LiveActivityDetail(state: state, isStale: context.isStale)
                        .padding(.horizontal, 4)
                }
            } compactLeading: {
                LeafyPixelImage(pose: state.pose, scale: 1)
                    .accessibilityHidden(true)
            } compactTrailing: {
                LiveActivityTrailing(state: state, isStale: context.isStale, expanded: false)
            } minimal: {
                LiveActivityMinimal(state: state, isStale: context.isStale)
            }
            .widgetURL(LiveActivityLinks.url(for: state))
            .keylineTint(LiveActivityPalette.accent)
        }
    }
}

#Preview("Lock Screen", as: .content, using: LeafyActivityAttributes(key: LeafyActivityAttributes.assistantKey)) {
    LeafyLiveActivity()
} contentStates: {
    LeafyActivityAttributes.ContentState.previewListening
    LeafyActivityAttributes.ContentState.previewThinking
    LeafyActivityAttributes.ContentState.previewTimer
    LeafyActivityAttributes.ContentState.previewDose
}

#Preview("Island expanded", as: .dynamicIsland(.expanded), using: LeafyActivityAttributes(key: LeafyActivityAttributes.doseKey)) {
    LeafyLiveActivity()
} contentStates: {
    LeafyActivityAttributes.ContentState.previewListening
    LeafyActivityAttributes.ContentState.previewTimer
    LeafyActivityAttributes.ContentState.previewDose
}

#Preview("Island compact", as: .dynamicIsland(.compact), using: LeafyActivityAttributes(key: LeafyActivityAttributes.assistantKey)) {
    LeafyLiveActivity()
} contentStates: {
    LeafyActivityAttributes.ContentState.previewListening
    LeafyActivityAttributes.ContentState.previewTimer
    LeafyActivityAttributes.ContentState.previewDose
}

#Preview("Island minimal", as: .dynamicIsland(.minimal), using: LeafyActivityAttributes(key: LeafyActivityAttributes.assistantKey)) {
    LeafyLiveActivity()
} contentStates: {
    LeafyActivityAttributes.ContentState.previewThinking
    LeafyActivityAttributes.ContentState.previewTimer
}
