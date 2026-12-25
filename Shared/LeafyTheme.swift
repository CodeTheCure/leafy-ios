import SwiftUI
import UIKit

/// Design tokens from Rivertide docs/DESIGN.md: dark-first near-black tonal surfaces, the Leafy
/// green accent used as a highlighter, a light "paper" theme. Components use these tokens only.
/// Colors used for text are a little stronger here than on the Mac, so that small text keeps a 4.5:1
/// contrast in both themes (`ContrastTests`).
enum LeafyTokens {
    static func dynamic(dark: UIColor, light: UIColor) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .light ? light : dark })
    }

    static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }
}

extension Color {
    // Surfaces step up in tone; hairlines are rare.
    static let lfBg = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0x0b0c0b), light: LeafyTokens.rgb(0xf5f5f2))
    static let lfBgRaised = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0x101211), light: LeafyTokens.rgb(0xfafaf7))
    static let lfSurface1 = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0x151716), light: LeafyTokens.rgb(0xffffff))
    static let lfSurface2 = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0x1b1d1c), light: LeafyTokens.rgb(0xeeeee9))
    static let lfSurface3 = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0x232624), light: LeafyTokens.rgb(0xe5e5df))
    static let lfSurface4 = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0x2c2f2d), light: LeafyTokens.rgb(0xdadad3))

    // Ink.
    static let lfInk = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0xf2f4f1), light: LeafyTokens.rgb(0x111311))
    static let lfInkMuted = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0xf2f4f1, 0.64), light: LeafyTokens.rgb(0x5c605c))
    static let lfInkFaint = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0xf2f4f1, 0.52), light: LeafyTokens.rgb(0x111311, 0.62))
    static let lfInkGhost = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0xf2f4f1, 0.24), light: LeafyTokens.rgb(0x111311, 0.24))
    static let lfHairline = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0xffffff, 0.08), light: LeafyTokens.rgb(0x111311, 0.10))
    static let lfHairlineStrong = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0xffffff, 0.14), light: LeafyTokens.rgb(0x111311, 0.16))
    /// Ghost-button fill: `rgb(255 255 255 / .07)`.
    static let lfGhost = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0xffffff, 0.07), light: LeafyTokens.rgb(0x111311, 0.06))

    // Accent — Leafy body green. A highlighter, never a block (except the one primary action).
    static let lfAccent = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0x8fd27a), light: LeafyTokens.rgb(0x2c7325))
    static let lfAccentStrong = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0x5cbf4a), light: LeafyTokens.rgb(0x276a20))
    static let lfAccentInk = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0x0d1f0b), light: LeafyTokens.rgb(0xffffff))
    static let lfAccentSoft = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0x8fd27a, 0.14), light: LeafyTokens.rgb(0x3f8f35, 0.12))

    // Status.
    static let lfAsk = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0xff8a3d), light: LeafyTokens.rgb(0xa34a0a))
    static let lfWarn = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0xe9a21a), light: LeafyTokens.rgb(0x8a5c00))
    static let lfDanger = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0xff6b8a), light: LeafyTokens.rgb(0xba2347))
    static let lfInfo = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0x7cc4ff), light: LeafyTokens.rgb(0x1c68a8))
    static let lfFocus = LeafyTokens.dynamic(dark: LeafyTokens.rgb(0xc8f2ad), light: LeafyTokens.rgb(0x3f8f35))
}

/// One radius system.
enum LeafyRadius {
    static let control: CGFloat = 12
    static let card: CGFloat = 18
    static let panel: CGFloat = 24
    static let chip: CGFloat = 10
}

enum LeafySpacing {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    /// Minimum touch target.
    static let target: CGFloat = 44
}

/// Calm motion: springs without bounce, short durations, opacity-only under reduced motion.
enum LeafyMotion {
    static let spring = Animation.spring(duration: 0.4, bounce: 0)
    static let micro = Animation.easeOut(duration: 0.12)
    static let colour = Animation.easeOut(duration: 0.16)
    static let panel = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.24)
    static let materialize = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.32)
    static let reduced = Animation.easeOut(duration: 0.15)

    static func standard(reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : spring
    }
}

extension Font {
    /// Editorial display headline (SF, Dynamic Type).
    static let lfDisplay = Font.system(.largeTitle, design: .default).weight(.semibold)
    static let lfTitle = Font.system(.title2, design: .default).weight(.semibold)
    static let lfHeadline = Font.system(.headline, design: .default)
    static let lfBody = Font.system(.body, design: .default)
    static let lfCallout = Font.system(.callout, design: .default)
    /// Tiny mono labels ("keycap" style).
    static let lfMono = Font.system(.caption, design: .monospaced)
    static let lfNumber = Font.system(.title, design: .rounded).weight(.semibold).monospacedDigit()
}
