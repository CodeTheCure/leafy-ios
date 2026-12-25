import AppIntents
import SwiftUI
import WidgetKit

/// Control Center / Lock Screen / Action button control (iOS 18): opens Leafy, listening.
@available(iOS 18.0, *)
struct LeafyTalkControl: ControlWidget {
    static let kind = "org.codethecure.leafy.talk"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenLeafyAssistantIntent()) {
                Label("Talk to Leafy", systemImage: "mic.fill")
            }
        }
        .displayName("Talk to Leafy")
        .description("Open Leafy, ready to listen.")
    }
}
