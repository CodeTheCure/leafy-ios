import SwiftUI
import WidgetKit

// Quick-talk widget content (shared with the app's widget gallery).

/// Home Screen: one big button — tap and Leafy opens, listening.
struct WidgetQuickTalkSmallView: View {
    var body: some View {
        Button(intent: OpenLeafyAssistantIntent()) {
            VStack(spacing: 8) {
                WidgetLeafyImage(pose: "wave-hi", scale: 2.5, label: nil)
                Label("Talk to Leafy", systemImage: "mic.fill")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(Color.lfAccentInk)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: LeafySpacing.target)
                    .background(Color.lfAccent, in: Capsule())
                    .widgetAccentable()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Talk to Leafy")
        .accessibilityHint("Opens Leafy, ready to listen.")
        .widgetURL(WidgetLinks.talk)
    }
}

/// Lock Screen: a mic in a circle.
struct WidgetQuickTalkCircularView: View {
    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            Image(systemName: "mic.fill")
                .font(.title2)
                .widgetAccentable()
        }
        .accessibilityLabel("Talk to Leafy")
        .widgetURL(WidgetLinks.talk)
    }
}
