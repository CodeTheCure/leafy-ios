import SwiftUI
import WidgetKit

struct QuickTalkEntry: TimelineEntry {
    let date: Date
}

/// Nothing changes over time: one entry, never reloaded.
struct QuickTalkProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickTalkEntry { QuickTalkEntry(date: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (QuickTalkEntry) -> Void) {
        completion(QuickTalkEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickTalkEntry>) -> Void) {
        completion(Timeline(entries: [QuickTalkEntry(date: Date())], policy: .never))
    }
}

/// One big button: tap and Leafy opens, listening.
struct QuickTalkWidget: Widget {
    static let kind = "LeafyQuickTalk"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: QuickTalkProvider()) { _ in
            QuickTalkView()
                .containerBackground(Color.lfBg, for: .widget)
        }
        .configurationDisplayName("Talk to Leafy")
        .description("Tap to talk to Leafy.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

struct QuickTalkView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if family == .accessoryCircular {
            WidgetQuickTalkCircularView()
        } else {
            WidgetQuickTalkSmallView()
        }
    }
}

#Preview("Quick talk", as: .systemSmall) {
    QuickTalkWidget()
} timeline: {
    QuickTalkEntry(date: .now)
}

#Preview("Quick talk, Lock Screen", as: .accessoryCircular) {
    QuickTalkWidget()
} timeline: {
    QuickTalkEntry(date: .now)
}
