import LeafyCore
import SwiftUI

/// Animated Leafy, drawn straight from the pose pack: pixel-crisp at any size, blinking and
/// breathing per `LeafyAnimations`, holding still under Reduce Motion (system or Leafy setting).
/// One-shot moods settle into their follow-up mood (e.g. success → idle).
struct LeafySpriteView: View {
    var mood: LeafyMood
    /// Freeze on one pose instead of animating a mood.
    var pose: String?
    /// Points per Leafy pixel (4 → 96 × 112 pt).
    var scale: CGFloat = 4
    /// Accessible description; nil makes Leafy decorative.
    var label: String?
    var onSettle: ((LeafyMood) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var playing: LeafyMood?
    @State private var startedAt = Date()

    private var reduceMotion: Bool { systemReduceMotion || AppSettings.shared.reduceMotion }

    var body: some View {
        let current = playing ?? mood
        Group {
            if let pose {
                LeafyPixelImage(pose: pose, scale: scale)
            } else if reduceMotion {
                // Hold still: the first pose of the settled mood, no bob, no blink.
                let state = LeafyAnimations.frameAt(LeafyAnimations.settledMood(current), elapsedMs: 0, reducedMotion: true)
                LeafyPixelImage(pose: state.pose, scale: scale)
            } else {
                TimelineView(.periodic(from: startedAt, by: 1.0 / 20.0)) { timeline in
                    let elapsed = Int(timeline.date.timeIntervalSince(startedAt) * 1000)
                    let state = LeafyAnimations.frameAt(current, elapsedMs: elapsed)
                    LeafyPixelImage(pose: state.pose, blink: state.blink, offsetY: state.offsetY, scale: scale)
                        .onChange(of: state.done) { _, done in
                            guard done else { return }
                            let next = LeafyAnimations.settledMood(current)
                            playing = next
                            startedAt = Date()
                            onSettle?(next)
                        }
                }
            }
        }
        .frame(width: 24 * scale, height: 28 * scale)
        .accessibilityElement()
        .accessibilityLabel(label ?? "")
        .accessibilityHidden(label == nil)
        .accessibilityAddTraits(.isImage)
        .onChange(of: mood) { _, newMood in
            playing = nil
            startedAt = Date()
            _ = newMood
        }
    }
}

#Preview("Leafy moods") {
    ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110))]) {
            ForEach(LeafyMood.allCases, id: \.self) { mood in
                VStack {
                    LeafySpriteView(mood: mood, scale: 3)
                    Text(mood.rawValue).font(.lfMono).foregroundStyle(Color.lfInkMuted)
                }
            }
        }
        .padding()
    }
    .background(Color.lfBg)
}
