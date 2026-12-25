import SwiftUI
import WidgetKit

/// Everything the widget extension offers: Home and Lock Screen widgets, the Live Activity
/// (Dynamic Island) and, on iOS 18, the Control Center control.
@main
struct LeafyWidgetBundle: WidgetBundle {
    var body: some Widget {
        LeafyStatusWidget()
        QuickTalkWidget()
        LeafyLiveActivity()
        if #available(iOS 18.0, *) {
            LeafyTalkControl()
        }
    }
}
