@testable import Leafy
import SwiftUI
import Testing
import UIKit

/// Small text has to stay readable for tired eyes: at least 4.5:1 (WCAG AA) on every surface it sits on.
@Suite("Text contrast")
struct ContrastTests {
    private static let minimum = 4.5
    private static let text: [(String, Color)] = [
        ("ink", .lfInk), ("muted", .lfInkMuted), ("faint", .lfInkFaint), ("accent", .lfAccent),
        ("ask", .lfAsk), ("warn", .lfWarn), ("danger", .lfDanger), ("info", .lfInfo),
    ]
    private static let surfaces: [(String, Color)] = [
        ("background", .lfBg), ("raised", .lfBgRaised), ("surface 1", .lfSurface1), ("surface 2", .lfSurface2),
    ]

    @Test(arguments: [UIUserInterfaceStyle.dark, .light])
    func textIsReadableOnEverySurface(style: UIUserInterfaceStyle) {
        for (surfaceName, surface) in Self.surfaces {
            let back = Self.components(surface, style)
            for (name, color) in Self.text {
                let ratio = Self.contrast(Self.blend(Self.components(color, style), over: back), back)
                #expect(ratio >= Self.minimum, "\(name) on \(surfaceName): \(ratio)")
            }
        }
    }

    /// Banners, quoted messages, pressed buttons and highlighted cards carry only these two.
    @Test(arguments: [UIUserInterfaceStyle.dark, .light])
    func plainTextIsReadableOnRaisedAndTintedSurfaces(style: UIUserInterfaceStyle) {
        let card = Self.components(.lfSurface1, style)
        let backs = [Self.components(.lfSurface3, style), Self.components(.lfSurface4, style),
                     Self.blend(Self.components(.lfAccentSoft, style), over: card)]
        for (index, back) in backs.enumerated() {
            for (name, color) in Self.text.prefix(2) {
                let ratio = Self.contrast(Self.blend(Self.components(color, style), over: back), back)
                #expect(ratio >= Self.minimum, "\(name) on surface \(index): \(ratio)")
            }
        }
    }

    /// `SeverityBadge` and status chips: a color on 14% of itself, on a card.
    @Test(arguments: [UIUserInterfaceStyle.dark, .light])
    func coloredLabelsAreReadableOnTheirOwnTint(style: UIUserInterfaceStyle) {
        let card = Self.components(.lfSurface1, style)
        for (name, color) in Self.text.dropFirst(3) {
            let front = Self.components(color, style)
            let back = Self.blend(Array(front.prefix(3)) + [0.14], over: card)
            let ratio = Self.contrast(front, back)
            #expect(ratio >= Self.minimum, "\(name) label: \(ratio)")
        }
    }

    @Test(arguments: [UIUserInterfaceStyle.dark, .light])
    func theMainButtonIsReadable(style: UIUserInterfaceStyle) {
        #expect(Self.contrast(Self.components(.lfAccentInk, style), Self.components(.lfAccent, style)) >= Self.minimum)
    }

    private static func components(_ color: Color, _ style: UIUserInterfaceStyle) -> [Double] {
        var (red, green, blue, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
            .getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue, alpha].map(Double.init)
    }

    private static func blend(_ front: [Double], over back: [Double]) -> [Double] {
        (0..<3).map { front[$0] * front[3] + back[$0] * (1 - front[3]) } + [1]
    }

    private static func contrast(_ one: [Double], _ other: [Double]) -> Double {
        let (light, dark) = (max(luminance(one), luminance(other)), min(luminance(one), luminance(other)))
        return (light + 0.05) / (dark + 0.05)
    }

    private static func luminance(_ color: [Double]) -> Double {
        let linear = color.prefix(3).map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }
}
