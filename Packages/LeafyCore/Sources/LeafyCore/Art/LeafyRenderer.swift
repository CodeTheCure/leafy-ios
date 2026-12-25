import CoreGraphics
import Foundation

/// Paints Leafy frames into `CGImage`s with hard pixel edges: every grid cell becomes an exact
/// `scale × scale` block (nearest-neighbour by construction). Images are cached per frame.
public enum LeafyRenderer {
    /// A palette override, e.g. a monochrome palette for a template or lock-screen image.
    public typealias Palette = [UInt8: RGBA8]

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var images: [String: CGImage] = [:]

        func image(for key: String, make: () -> CGImage?) -> CGImage? {
            lock.lock()
            if let cached = images[key] {
                lock.unlock()
                return cached
            }
            lock.unlock()
            guard let image = make() else { return nil }
            lock.lock()
            if images.count > 400 { images.removeAll(keepingCapacity: true) }
            images[key] = image
            lock.unlock()
            return image
        }
    }

    private static let cache = Cache()

    /// The frame for `pose` at `scale` device pixels per grid pixel (1 = 24×28 image).
    public static func image(pose: String, blink: Bool = false, offsetY: Int = 0, scale: Int = 1,
                             palette: Palette? = nil, paletteKey: String = "default",
                             pack: PosePack = .shared) -> CGImage? {
        let key = "\(pose)|\(blink)|\(offsetY)|\(scale)|\(paletteKey)"
        return cache.image(for: key) {
            let rows = LeafyFrames.frame(pack.poseOrNeutral(pose), blink: blink, offsetY: offsetY)
            return render(rows: rows, scale: scale, palette: palette ?? pack.palette)
        }
    }

    public static func image(_ state: LeafyFrameState, scale: Int = 1, pack: PosePack = .shared) -> CGImage? {
        image(pose: state.pose, blink: state.blink, offsetY: state.offsetY, scale: scale, pack: pack)
    }

    /// A palette that paints every opaque pixel in one colour (for tinted lock-screen widgets).
    public static func monochrome(_ color: RGBA8, pack: PosePack = .shared) -> Palette {
        pack.palette.mapValues { original in
            RGBA8(r: color.r, g: color.g, b: color.b, a: original.a == 0 ? 0 : (original.a < 128 ? original.a : color.a))
        }
    }

    /// Renders rows of palette keys to an sRGB premultiplied RGBA image.
    public static func render(rows: [[UInt8]], scale: Int, palette: Palette) -> CGImage? {
        let cell = max(1, scale)
        let gridHeight = rows.count
        let gridWidth = rows.first?.count ?? 0
        guard gridWidth > 0, gridHeight > 0 else { return nil }
        let width = gridWidth * cell
        let height = gridHeight * cell
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * height)
        for (gy, row) in rows.enumerated() {
            for (gx, key) in row.enumerated() where key != PosePack.transparent {
                guard let color = palette[key], color.a > 0 else { continue }
                let alpha = UInt16(color.a)
                let r = UInt8((UInt16(color.r) * alpha) / 255)
                let g = UInt8((UInt16(color.g) * alpha) / 255)
                let b = UInt8((UInt16(color.b) * alpha) / 255)
                for dy in 0..<cell {
                    let base = (gy * cell + dy) * bytesPerRow + gx * cell * 4
                    for dx in 0..<cell {
                        let offset = base + dx * 4
                        buffer[offset] = r
                        buffer[offset + 1] = g
                        buffer[offset + 2] = b
                        buffer[offset + 3] = color.a
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(buffer) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
