import LeafyCore
import SwiftUI

/// A single, static Leafy pose drawn pixel-crisp (nearest-neighbour). Used by widgets, the Live
/// Activity and anywhere Leafy should hold still. `LeafySpriteView` (app only) animates moods.
struct LeafyPixelImage: View {
    var pose: String
    var blink: Bool = false
    var offsetY: Int = 0
    /// Points per grid pixel. 4 → 96 × 112 pt.
    var scale: CGFloat = 4
    var label: String?

    var body: some View {
        let size = CGSize(width: 24 * scale, height: 28 * scale)
        // Pre-scale so every grid pixel is an exact block even where SwiftUI ignores interpolation.
        let image = LeafyRenderer.image(pose: pose, blink: blink, offsetY: offsetY, scale: 8)
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.none)
                    .antialiased(false)
            } else {
                Color.clear
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityElement()
        .accessibilityLabel(label ?? "")
        .accessibilityHidden(label == nil)
    }
}
