import LeafyCore
import SwiftUI
import WidgetKit

struct LeafyStatusEntry: TimelineEntry {
    let date: Date
    /// Evaluated at `date`.
    let snapshot: WidgetSnapshot
    /// False until the app has written a snapshot (fresh install).
    let hasData: Bool
    var relevance: TimelineEntryRelevance?

    var content: WidgetStatusContent { WidgetStatusContent(date: date, snapshot: snapshot, hasData: hasData) }
}

/// Reads the app's snapshot and lays out entries at every moment something changes (a dose
/// becomes due, a reminder passes, the greeting turns), so the widget stays right without the app.
struct LeafyStatusProvider: TimelineProvider {
    /// Re-read the file at least this often even when nothing is scheduled.
    static let idleRefresh: TimeInterval = 3 * 60 * 60

    func placeholder(in context: Context) -> LeafyStatusEntry {
        LeafyStatusEntry(date: Date(), snapshot: .sample(), hasData: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (LeafyStatusEntry) -> Void) {
        let now = Date()
        if context.isPreview {
            completion(LeafyStatusEntry(date: now, snapshot: .sample(now: now), hasData: true))
            return
        }
        completion(Self.entry(at: now, stored: WidgetSnapshotStore.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LeafyStatusEntry>) -> Void) {
        let now = Date()
        guard let stored = WidgetSnapshotStore.read() else {
            let entry = Self.entry(at: now, stored: nil)
            completion(Timeline(entries: [entry], policy: .after(now.addingTimeInterval(Self.idleRefresh))))
            return
        }
        let dates = [now] + stored.timelineDates(after: now)
        let entries = dates.map { Self.entry(at: $0, stored: stored) }
        let reload = min(dates.last ?? now, now.addingTimeInterval(24 * 60 * 60))
        let policy: TimelineReloadPolicy = dates.count > 1 ? .after(reload) : .after(now.addingTimeInterval(Self.idleRefresh))
        completion(Timeline(entries: entries, policy: policy))
    }

    static func entry(at date: Date, stored: WidgetSnapshot?) -> LeafyStatusEntry {
        guard let stored else {
            return LeafyStatusEntry(date: date, snapshot: .placeholder(now: date), hasData: false)
        }
        let snapshot = stored.resolved(at: date)
        // Float to the top of a Smart Stack while a dose is due.
        let relevance: TimelineEntryRelevance? = snapshot.nextDose?.state == .due
            ? TimelineEntryRelevance(score: 1, duration: DoseSchedule.dueLead)
            : nil
        return LeafyStatusEntry(date: date, snapshot: snapshot, hasData: true, relevance: relevance)
    }
}

struct LeafyStatusWidget: Widget {
    static let kind = "LeafyStatus"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: LeafyStatusProvider()) { entry in
            LeafyStatusView(entry: entry)
                .containerBackground(Color.lfBg, for: .widget)
        }
        .configurationDisplayName("Leafy")
        .description("Leafy with your next dose, reminder or appointment.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct LeafyStatusView: View {
    let entry: LeafyStatusEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .systemMedium: WidgetStatusMediumView(entry: entry.content)
        case .accessoryCircular: WidgetStatusCircularView(entry: entry.content)
        case .accessoryRectangular: WidgetStatusRectangularView(entry: entry.content)
        case .accessoryInline: WidgetStatusInlineView(entry: entry.content)
        default: WidgetStatusSmallView(entry: entry.content)
        }
    }
}

// MARK: - Previews

#Preview("Small", as: .systemSmall) {
    LeafyStatusWidget()
} timeline: {
    LeafyStatusEntry(date: .now, snapshot: .sample(), hasData: true)
    LeafyStatusEntry(date: .now, snapshot: .placeholder(), hasData: false)
}

#Preview("Medium", as: .systemMedium) {
    LeafyStatusWidget()
} timeline: {
    LeafyStatusEntry(date: .now, snapshot: .sample(), hasData: true)
    LeafyStatusEntry(date: .now, snapshot: .sample().resolved(at: .now.addingTimeInterval(45 * 60)), hasData: true)
}

#Preview("Circular", as: .accessoryCircular) {
    LeafyStatusWidget()
} timeline: {
    LeafyStatusEntry(date: .now, snapshot: .sample(), hasData: true)
}

#Preview("Rectangular", as: .accessoryRectangular) {
    LeafyStatusWidget()
} timeline: {
    LeafyStatusEntry(date: .now, snapshot: .sample(), hasData: true)
}

#Preview("Inline", as: .accessoryInline) {
    LeafyStatusWidget()
} timeline: {
    LeafyStatusEntry(date: .now, snapshot: .sample(), hasData: true)
}
