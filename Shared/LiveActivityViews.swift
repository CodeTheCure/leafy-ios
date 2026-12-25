import SwiftUI
import WidgetKit

// The Live Activity's content views (Lock Screen banner and Dynamic Island regions), shared with
// the app's widget gallery. Pure SwiftUI over `LeafyActivityAttributes.ContentState`.

/// Island colours: the Dynamic Island is black whatever the theme, so these are fixed (the dark
/// values of the Leafy tokens), not the light/dark-adaptive `Color.lf*`.
enum LiveActivityPalette {
    static let background = Color.black
    static let ink = Color.white
    static let inkMuted = Color.white.opacity(0.64)
    static let inkFaint = Color.white.opacity(0.52)
    static let accent = Color(red: 0x8f / 255, green: 0xd2 / 255, blue: 0x7a / 255)
    static let accentInk = Color(red: 0x0d / 255, green: 0x1f / 255, blue: 0x0b / 255)
    static let danger = Color(red: 0xff / 255, green: 0x6b / 255, blue: 0x8a / 255)
}

enum LiveActivityLinks {
    static func url(for state: LeafyActivityAttributes.ContentState) -> URL {
        switch state.kind {
        case .assistant: return URL(string: "leafy://type")!
        case .timer: return URL(string: "leafy://notes/reminders")!
        case .dose: return URL(string: "leafy://journal/medications")!
        }
    }
}

// MARK: - Lock Screen / banner

struct LiveActivityLockScreenView: View {
    let state: LeafyActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            LeafyPixelImage(pose: state.pose, scale: 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    LiveActivityHeadline(state: state, isStale: isStale)
                    Spacer(minLength: 8)
                    LiveActivityTrailing(state: state, isStale: isStale, expanded: true)
                }
                LiveActivityDetail(state: state, isStale: isStale)
            }
        }
        .padding(16)
        .foregroundStyle(LiveActivityPalette.ink)
    }
}

// MARK: - Regions

struct LiveActivityHeadline: View {
    let state: LeafyActivityAttributes.ContentState
    let isStale: Bool
    var showsNames = LockScreenPrivacy.showsNames

    var body: some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(LiveActivityPalette.ink)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .accessibilityLabel(state.accessibilitySummary(showsNames: showsNames))
            .privacySensitive()
    }

    private var text: String {
        let isTimerDone = state.kind == .timer && (isStale || (state.timerEnd.map { $0 <= Date() } ?? false))
        return isTimerDone ? "Time's up" : state.title(showsNames: showsNames)
    }
}

struct LiveActivityTrailing: View {
    let state: LeafyActivityAttributes.ContentState
    let isStale: Bool
    let expanded: Bool

    var body: some View {
        switch state.kind {
        case .assistant:
            Image(systemName: (state.phase ?? .listening).symbol)
                .font(expanded ? .title3 : .body)
                .foregroundStyle(state.phase == .error ? LiveActivityPalette.danger : LiveActivityPalette.accent)
                .accessibilityLabel(state.phase?.title ?? "Leafy")
        case .timer:
            if let start = state.timerStart, let end = state.timerEnd, end > Date(), !isStale {
                Text(timerInterval: start...end, countsDown: true)
                    .monospacedDigit()
                    .font(expanded ? .title3.weight(.semibold) : .body.weight(.semibold))
                    .foregroundStyle(LiveActivityPalette.accent)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: expanded ? 96 : 52, alignment: .trailing)
            } else {
                Image(systemName: "bell.fill")
                    .foregroundStyle(LiveActivityPalette.accent)
                    .accessibilityLabel("Time's up")
            }
        case .dose:
            if let time = state.doseTime {
                Text(time, format: .dateTime.hour().minute())
                    .font(expanded ? .title3.weight(.semibold) : .body.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(LiveActivityPalette.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else {
                Image(systemName: "pills.fill").foregroundStyle(LiveActivityPalette.accent)
            }
        }
    }
}

struct LiveActivityDetail: View {
    let state: LeafyActivityAttributes.ContentState
    let isStale: Bool
    var showsNames = LockScreenPrivacy.showsNames

    var body: some View {
        switch state.kind {
        case .assistant:
            if !detail.isEmpty {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(LiveActivityPalette.inkMuted)
                    .lineLimit(3)
                    .privacySensitive()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .timer:
            VStack(alignment: .leading, spacing: 4) {
                if let start = state.timerStart, let end = state.timerEnd, end > start {
                    ProgressView(timerInterval: start...end, countsDown: true) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .tint(LiveActivityPalette.accent)
                    .accessibilityHidden(true)
                }
                if !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(LiveActivityPalette.inkMuted)
                        .lineLimit(1)
                        .privacySensitive()
                }
            }
        case .dose:
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusText)
                        .font(.subheadline)
                        .foregroundStyle(LiveActivityPalette.inkMuted)
                        .lineLimit(1)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(LiveActivityPalette.inkFaint)
                            .lineLimit(1)
                            .privacySensitive()
                    }
                }
                Spacer(minLength: 8)
                if let medicationId = state.medicationId, let time = state.doseTime {
                    Button(intent: MarkDoseTakenIntent(medicationId: medicationId, scheduledFor: time)) {
                        Label("Taken", systemImage: "checkmark")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LiveActivityPalette.accentInk)
                            .padding(.horizontal, 14)
                            .frame(minHeight: LeafySpacing.target)
                            .background(LiveActivityPalette.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Mark \(showsNames ? state.doseName ?? "dose" : "medicine") taken")
                }
            }
        }
    }

    private var detail: String { state.visibleDetail(showsNames: showsNames) }

    private var statusText: String {
        guard let time = state.doseTime else { return "Due now" }
        let clock = time.formatted(date: .omitted, time: .shortened)
        return time <= Date() ? "Due since \(clock)" : "Due at \(clock)"
    }
}

struct LiveActivityMinimal: View {
    let state: LeafyActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        switch state.kind {
        case .assistant:
            Image(systemName: (state.phase ?? .listening).symbol)
                .foregroundStyle(LiveActivityPalette.accent)
                .accessibilityLabel(state.accessibilitySummary(showsNames: LockScreenPrivacy.showsNames))
        case .timer:
            if let start = state.timerStart, let end = state.timerEnd, end > Date(), !isStale {
                ProgressView(timerInterval: start...end, countsDown: true) {
                    EmptyView()
                } currentValueLabel: {
                    Image(systemName: "timer").font(.caption2)
                }
                .progressViewStyle(.circular)
                .tint(LiveActivityPalette.accent)
                .accessibilityLabel(state.accessibilitySummary(showsNames: LockScreenPrivacy.showsNames))
            } else {
                Image(systemName: "bell.fill").foregroundStyle(LiveActivityPalette.accent)
            }
        case .dose:
            Image(systemName: "pills.fill")
                .foregroundStyle(LiveActivityPalette.accent)
                .accessibilityLabel(state.accessibilitySummary(showsNames: LockScreenPrivacy.showsNames))
        }
    }
}

// MARK: - Previews

extension LeafyActivityAttributes.ContentState {
    static let previewListening = LeafyActivityAttributes.ContentState(
        kind: .assistant, phase: .listening, headline: "Listening",
        detail: "Log a headache, about a six", pose: LeafyActivityAttributes.Phase.listening.pose)
    static let previewThinking = LeafyActivityAttributes.ContentState(
        kind: .assistant, phase: .thinking, headline: "Thinking",
        detail: "What's next for today?", pose: LeafyActivityAttributes.Phase.thinking.pose)
    static let previewTimer = LeafyActivityAttributes.ContentState(
        kind: .timer, headline: "Tea", detail: "Timer for 10 minutes", pose: "coffee",
        timerStart: .now, timerEnd: .now.addingTimeInterval(10 * 60))
    static let previewDose = LeafyActivityAttributes.ContentState(
        kind: .dose, headline: "Ondansetron 8 mg", detail: "For nausea. Take with water.", pose: "notification",
        medicationId: "sample-ondansetron", doseName: "Ondansetron 8 mg", doseTime: .now.addingTimeInterval(20 * 60))
}
