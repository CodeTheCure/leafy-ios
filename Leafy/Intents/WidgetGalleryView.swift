import LeafyCore
import SwiftUI
import WidgetKit

/// Real-size previews of Leafy's widgets and Live Activity, drawn with the same views the widget
/// extension uses (`Shared/Widget*Views.swift`, `Shared/LiveActivityViews.swift`). Built from the
/// person's own data, or sample data when nothing is set up yet. For screenshots and design
/// review; touches are off on the previews because their buttons would really log doses.
struct WidgetGalleryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var now = Date()

    /// The person's data, or sample data when nothing is scheduled yet.
    static func snapshot(now: Date) -> WidgetSnapshot {
        let live = WidgetBridge.snapshot(from: LeafyStore.shared, sleepAtNight: AppSettings.shared.leafySleepsAtNight,
                                         now: now)
        return live.isEmpty ? .sample(now: now) : live
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                WidgetGalleryBoard(snapshot: Self.snapshot(now: now), now: now)
                    .padding(LeafySpacing.l)
            }
            .background(WidgetGalleryWallpaper().ignoresSafeArea())
            .navigationTitle("Widget gallery")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        now = Date()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .frame(minWidth: LeafySpacing.target, minHeight: LeafySpacing.target)
                    }
                    .accessibilityLabel("Refresh from your data")
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// Every widget family and Live Activity presentation at real size, in plain SwiftUI (no scroll
/// or navigation containers), so `ImageRenderer` can draw it too.
struct WidgetGalleryBoard: View {
    let snapshot: WidgetSnapshot
    let now: Date

    /// Point sizes of each family on a 6.3-inch iPhone.
    enum Size {
        static let small = CGSize(width: 170, height: 170)
        static let medium = CGSize(width: 364, height: 170)
        static let rectangular = CGSize(width: 172, height: 76)
        static let circular = CGSize(width: 76, height: 76)
        static let inline = CGSize(width: 257, height: 26)
        static let wide: CGFloat = 364
        static let compactIsland = CGSize(width: 250, height: 37)
        static let islandMinHeight: CGFloat = 150
        static let widgetPadding: CGFloat = 16
        static let widgetRadius: CGFloat = 22
    }

    private var content: WidgetStatusContent {
        WidgetStatusContent(date: now, snapshot: snapshot, hasData: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.xl) {
            homeScreen
            lockScreen
            dynamicIsland
            lockScreenActivity
        }
        .environment(\.colorScheme, .dark)
    }

    // MARK: Sections

    private var homeScreen: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.m) {
            WidgetGalleryHeader(title: "Home Screen", detail: "Leafy, small and medium, and Quick talk.")
            HStack(spacing: LeafySpacing.l) {
                homeWidget(Size.small, label: "Small Leafy widget") { WidgetStatusSmallView(entry: content) }
                homeWidget(Size.small, label: "Quick talk widget") { WidgetQuickTalkSmallView() }
            }
            homeWidget(Size.medium, label: "Medium Leafy widget") { WidgetStatusMediumView(entry: content) }
        }
    }

    private var lockScreen: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.m) {
            WidgetGalleryHeader(title: "Lock Screen", detail: "Inline, rectangular and circular.")
            lockWidget(Size.inline, label: "Inline widget") { WidgetStatusInlineView(entry: content) }
            HStack(spacing: LeafySpacing.m) {
                lockWidget(Size.rectangular, label: "Rectangular widget") { WidgetStatusRectangularView(entry: content) }
                lockWidget(Size.circular, label: "Circular widget", circle: true) { WidgetStatusCircularView(entry: content) }
                lockWidget(Size.circular, label: "Circular quick talk", circle: true) { WidgetQuickTalkCircularView() }
            }
        }
    }

    private var dynamicIsland: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.m) {
            WidgetGalleryHeader(title: "Dynamic Island", detail: "Compact and expanded: assistant, timer, next dose.")
            ForEach(activityStates, id: \.kind) { state in
                WidgetGalleryCompactIsland(state: state)
                    .frame(width: Size.compactIsland.width, height: Size.compactIsland.height)
                    .frame(maxWidth: .infinity)
                    .galleryPreview(label: "Dynamic Island, compact")
            }
            ForEach(activityStates, id: \.kind) { state in
                WidgetGalleryExpandedIsland(state: state)
                    .frame(width: Size.wide)
                    .frame(minHeight: Size.islandMinHeight)
                    .frame(maxWidth: .infinity)
                    .galleryPreview(label: "Dynamic Island, expanded")
            }
        }
    }

    private var lockScreenActivity: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.m) {
            WidgetGalleryHeader(title: "Live Activity", detail: "On the Lock Screen.")
            ForEach(activityStates, id: \.kind) { state in
                LiveActivityLockScreenView(state: state, isStale: false)
                    .frame(width: Size.wide)
                    .background(LiveActivityPalette.background.opacity(0.88),
                                in: RoundedRectangle(cornerRadius: LeafyRadius.panel, style: .continuous))
                    .frame(maxWidth: .infinity)
                    .galleryPreview(label: "Live Activity on the Lock Screen")
            }
        }
    }

    /// One state per kind, from real data where there is some.
    private var activityStates: [LeafyActivityAttributes.ContentState] {
        let end = now.addingTimeInterval(10 * 60)
        let timer = LeafyActivityAttributes.ContentState(
            kind: .timer, headline: "Tea", detail: "Ends at \(end.formatted(date: .omitted, time: .shortened))",
            pose: "coffee", timerStart: now, timerEnd: end)
        let dose = snapshot.nextDose.map { next in
            LeafyActivityAttributes.ContentState(
                kind: .dose, headline: next.displayName, pose: "notification", medicationId: next.medicationId,
                doseName: next.displayName, doseTime: next.scheduledFor)
        } ?? .previewDose
        return [.previewListening, timer, dose]
    }

    // MARK: Frames

    private func homeWidget<Content: View>(_ size: CGSize, label: String,
                                           @ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(Size.widgetPadding)
            .frame(width: size.width, height: size.height)
            .background(Color.lfBg, in: RoundedRectangle(cornerRadius: Size.widgetRadius, style: .continuous))
            .galleryPreview(label: label)
    }

    private func lockWidget<Content: View>(_ size: CGSize, label: String, circle: Bool = false,
                                           @ViewBuilder content: () -> Content) -> some View {
        content()
            .environment(\.widgetRenderingMode, .vibrant)
            .foregroundStyle(.white)
            .frame(width: size.width, height: size.height)
            .background {
                if circle { Circle().fill(Color.white.opacity(0.12)) }
            }
            .galleryPreview(label: label)
    }
}

// MARK: - Pieces

private struct WidgetGalleryHeader: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.lfHeadline).foregroundStyle(Color.lfInk)
            Text(detail).font(.footnote).foregroundStyle(Color.lfInkMuted)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A calm dark "wallpaper" so widgets read as they would on a phone.
struct WidgetGalleryWallpaper: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.06, green: 0.10, blue: 0.08), Color(red: 0.02, green: 0.03, blue: 0.03)],
                       startPoint: .top, endPoint: .bottom)
    }
}

/// The Dynamic Island while another app is open: Leafy on the left, status on the right.
private struct WidgetGalleryCompactIsland: View {
    let state: LeafyActivityAttributes.ContentState

    var body: some View {
        HStack {
            LeafyPixelImage(pose: state.pose, scale: 1)
            Spacer(minLength: 0)
            LiveActivityTrailing(state: state, isStale: false, expanded: false)
        }
        .padding(.horizontal, 14)
        .background(LiveActivityPalette.background, in: Capsule())
    }
}

/// The expanded Dynamic Island, laid out like ActivityKit's leading / center / trailing / bottom regions.
private struct WidgetGalleryExpandedIsland: View {
    let state: LeafyActivityAttributes.ContentState

    var body: some View {
        VStack(spacing: LeafySpacing.s) {
            HStack(alignment: .top, spacing: LeafySpacing.m) {
                LeafyPixelImage(pose: state.pose, scale: 2)
                LiveActivityHeadline(state: state, isStale: false)
                    .frame(maxWidth: .infinity)
                    .padding(.top, LeafySpacing.s)
                LiveActivityTrailing(state: state, isStale: false, expanded: true)
                    .padding(.top, LeafySpacing.s)
            }
            LiveActivityDetail(state: state, isStale: false)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, LeafySpacing.l)
        .background(LiveActivityPalette.background, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
    }
}

private extension View {
    /// Widget mocks are pictures: no touches (their buttons would log doses), grouped for VoiceOver.
    func galleryPreview(label: String) -> some View {
        self
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .allowsHitTesting(false)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
    }
}

#Preview("Widget gallery") {
    WidgetGalleryView()
        .environment(LeafyStore.shared)
}
