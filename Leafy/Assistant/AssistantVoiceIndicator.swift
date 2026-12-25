import SwiftUI

/// The voice state, told apart by shape and motion (never colour alone): a level-reactive ring while
/// listening, three dots while thinking, a progress capsule while working, waveform bars while
/// speaking, a check when done and a triangle on error. Everything holds still under Reduce Motion.
struct AssistantVoiceIndicator: View {
    enum Style: Equatable {
        case idle, listening, thinking, acting, confirming, speaking, done, error
    }

    var style: Style
    var level: Float
    var reduceMotion: Bool

    static let height: CGFloat = 56

    var body: some View {
        Group {
            switch style {
            case .idle: idle
            case .listening: listening
            case .thinking: thinking
            case .acting: acting
            case .confirming: symbol("hand.raised.fill", tint: .lfAsk)
            case .speaking: speaking
            case .done: symbol("checkmark.circle.fill", tint: .lfAccent)
            case .error: symbol("exclamationmark.triangle.fill", tint: .lfWarn)
            }
        }
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    // MARK: Shapes

    private var idle: some View {
        Circle()
            .strokeBorder(Color.lfInkGhost, style: StrokeStyle(lineWidth: 2, dash: [4, 5]))
            .frame(width: 44, height: 44)
            .overlay(Image(systemName: "mic").font(.body.weight(.medium)).foregroundStyle(Color.lfInkFaint))
    }

    private var listening: some View {
        let scale = reduceMotion ? 0.7 : 0.45 + CGFloat(level) * 0.55
        return ZStack {
            Circle().strokeBorder(Color.lfAccent, lineWidth: 3).frame(width: 52, height: 52)
            Circle()
                .fill(Color.lfAccentSoft)
                .frame(width: 52, height: 52)
                .scaleEffect(scale)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: level)
            Image(systemName: "mic.fill").font(.body.weight(.semibold)).foregroundStyle(Color.lfAccent)
        }
    }

    private var thinking: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { index in
                    let phase = reduceMotion ? 0.5 : (sin(time * 4 - Double(index) * 0.9) + 1) / 2
                    Circle()
                        .fill(Color.lfInkMuted)
                        .frame(width: 12, height: 12)
                        .opacity(0.35 + 0.65 * phase)
                        .offset(y: reduceMotion ? 0 : -4 * phase)
                }
            }
        }
    }

    private var acting: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let progress = reduceMotion ? 0.35 : (time.truncatingRemainder(dividingBy: 1.6)) / 1.6
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.lfSurface3)
                    Capsule()
                        .fill(Color.lfAccent)
                        .frame(width: width * 0.35)
                        .offset(x: reduceMotion ? 0 : (width * 1.35) * progress - width * 0.35)
                }
                .clipShape(Capsule())
            }
            .frame(width: 180, height: 12)
        }
    }

    private var speaking: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 5) {
                ForEach(0..<7, id: \.self) { index in
                    let resting: [CGFloat] = [0.35, 0.6, 0.85, 1, 0.85, 0.6, 0.35]
                    let wave = reduceMotion ? resting[index] : 0.3 + 0.7 * CGFloat(abs(sin(time * 5 + Double(index) * 0.7)))
                    Capsule()
                        .fill(Color.lfAccent)
                        .frame(width: 6, height: 40 * wave)
                }
            }
            .frame(height: 40)
        }
    }

    private func symbol(_ name: String, tint: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: 40, weight: .semibold))
            .foregroundStyle(tint)
    }
}

#Preview("Voice states") {
    VStack(spacing: 24) {
        ForEach([AssistantVoiceIndicator.Style.idle, .listening, .thinking, .acting, .confirming, .speaking, .done, .error], id: \.self) { style in
            AssistantVoiceIndicator(style: style, level: 0.6, reduceMotion: false)
        }
    }
    .padding()
    .background(Color.lfBg)
}

extension AssistantVoiceIndicator.Style: Hashable {}
