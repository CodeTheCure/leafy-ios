import LeafyCore
import SwiftUI

// Component recipes from docs/DESIGN.md. Every screen builds from these so the app reads as one system.

/// Card: `surface-1`, radius 18, no border.
struct LeafyCard<Content: View>: View {
    var padding: CGFloat = LeafySpacing.l
    var tone: Color = .lfSurface1
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.m) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(tone, in: RoundedRectangle(cornerRadius: LeafyRadius.card, style: .continuous))
    }
}

/// Primary pill (44–48 pt). `accent` for the single most important action in a view,
/// otherwise an inverted ink pill.
struct PillButtonStyle: ButtonStyle {
    enum Kind { case accent, ink, ghost, danger }
    var kind: Kind = .accent
    var fullWidth = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.lfHeadline)
            .padding(.horizontal, LeafySpacing.xl)
            .frame(minHeight: 48)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .foregroundStyle(foreground)
            .background(background(pressed: configuration.isPressed), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(LeafyMotion.micro, value: configuration.isPressed)
            .contentShape(Capsule())
            .modifier(DimsWhenOff())
    }

    private var foreground: Color {
        switch kind {
        case .accent: return .lfAccentInk
        case .ink: return .lfBg
        case .ghost: return .lfInk
        case .danger: return .lfDanger
        }
    }

    private func background(pressed: Bool) -> Color {
        switch kind {
        case .accent: return pressed ? .lfAccentStrong : .lfAccent
        case .ink: return .lfInk.opacity(pressed ? 0.85 : 1)
        case .ghost: return pressed ? .lfSurface4 : .lfGhost
        case .danger: return .lfDanger.opacity(pressed ? 0.22 : 0.14)
        }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var leafyPrimary: PillButtonStyle { PillButtonStyle(kind: .accent) }
    static var leafyInk: PillButtonStyle { PillButtonStyle(kind: .ink) }
    static var leafyGhost: PillButtonStyle { PillButtonStyle(kind: .ghost) }
    static var leafyDanger: PillButtonStyle { PillButtonStyle(kind: .danger) }
    static func leafy(_ kind: PillButtonStyle.Kind, fullWidth: Bool = true) -> PillButtonStyle {
        PillButtonStyle(kind: kind, fullWidth: fullWidth)
    }
}

/// A plain words-only button whose whole 44 pt area can be tapped.
struct TextLinkButtonStyle: ButtonStyle {
    var color: Color = .lfAccent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(color)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .frame(minWidth: LeafySpacing.target, minHeight: LeafySpacing.target)
            .contentShape(Rectangle())
            .modifier(DimsWhenOff())
    }
}

/// A button that can't be used yet looks that way, so a tap that does nothing isn't a puzzle.
private struct DimsWhenOff: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.opacity(isEnabled ? 1 : 0.4)
    }
}

/// Small ghost chip button (44 pt target).
struct ChipButtonStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.lfCallout.weight(.medium))
            .padding(.horizontal, LeafySpacing.m + 2)
            .frame(minHeight: LeafySpacing.target)
            .foregroundStyle(selected ? Color.lfAccentInk : Color.lfInk)
            .background(selected ? Color.lfAccent : (configuration.isPressed ? Color.lfSurface4 : Color.lfGhost), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .contentShape(Capsule())
            .modifier(DimsWhenOff())
    }
}

/// Section header: sentence-case title with an optional trailing action.
struct SectionHeader<Trailing: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the largest sizes the control goes under the title, so neither is squeezed.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: LeafySpacing.s))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.lfHeadline)
                    .foregroundStyle(Color.lfInk)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle).font(.footnote).foregroundStyle(Color.lfInkMuted)
                }
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: LeafySpacing.s) }
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// 32 pt icon chip (`radius 10`, ghost fill) with an SF Symbol.
struct IconChip: View {
    var systemName: String
    var tint: Color = .lfInk
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(Color.lfGhost, in: RoundedRectangle(cornerRadius: LeafyRadius.chip, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension View {
    /// For a symbol in a fixed round button: it grows with the text size, but not past its circle.
    func leafyIconInCircle() -> some View { dynamicTypeSize(...DynamicTypeSize.accessibility1) }
}

/// Empty states: Leafy pose + one sentence + one action.
struct EmptyStateView: View {
    var pose: String = "peek-curious"
    var message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: LeafySpacing.l) {
            LeafyPixelImage(pose: pose, scale: 3)
            Text(message)
                .font(.lfBody)
                .foregroundStyle(Color.lfInkMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.leafy(.ghost, fullWidth: false))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, LeafySpacing.xxl)
        .padding(.horizontal, LeafySpacing.l)
        .accessibilityElement(children: .combine)
    }
}

/// Two-beat editorial headline: second beat in faint ink ("You speak. / Leafy remembers.").
struct TwoBeatHeadline: View {
    var first: String
    var second: String?

    var body: some View {
        (Text(first).foregroundStyle(Color.lfInk) + Text(second.map { " \($0)" } ?? "").foregroundStyle(Color.lfInkFaint))
            .font(.lfDisplay)
            .tracking(-0.6)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A row with an icon chip, a title, a subtitle and an optional trailing view.
struct LeafyRow<Trailing: View>: View {
    var systemImage: String?
    var tint: Color = .lfInk
    var title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: LeafySpacing.m) {
            if let systemImage { IconChip(systemName: systemImage, tint: tint) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.lfBody).foregroundStyle(Color.lfInk)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.footnote).foregroundStyle(Color.lfInkMuted)
                }
            }
            Spacer(minLength: LeafySpacing.s)
            trailing
        }
        .frame(minHeight: LeafySpacing.target)
        .contentShape(Rectangle())
    }
}

extension LeafyRow where Trailing == EmptyView {
    init(systemImage: String? = nil, tint: Color = .lfInk, title: String, subtitle: String? = nil) {
        self.init(systemImage: systemImage, tint: tint, title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// Severity pill: number + word, coloured by tone (never colour alone — the word is always shown).
struct SeverityBadge: View {
    var severity: Int

    var body: some View {
        HStack(spacing: 4) {
            Text("\(severity)").font(.lfCallout.weight(.semibold)).monospacedDigit()
            Text(Severity.word(for: severity)).font(.footnote)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 28)
        .foregroundStyle(tint)
        .background(tint.opacity(0.14), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Severity \(severity) of 10, \(Severity.word(for: severity))")
    }

    private var tint: Color {
        switch severity {
        case ..<4: return .lfAccent
        case 4..<7: return .lfWarn
        default: return .lfDanger
        }
    }
}

/// The "not a doctor" footer used by Chat and the assistant.
struct NotADoctorFooter: View {
    var body: some View {
        Text("Leafy isn't a doctor. Check medical decisions with your care team. In an emergency, call your local emergency number.")
            .font(.footnote)
            .foregroundStyle(Color.lfInkFaint)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("Leafy isn't a doctor. Check medical decisions with your care team. In an emergency, call your local emergency number.")
    }
}

/// Non-blocking status banner; errors stay until dismissed.
struct BannerView: View {
    var banner: AppModel.Banner
    var dismiss: () -> Void

    var body: some View {
        HStack(spacing: LeafySpacing.m) {
            Image(systemName: icon).foregroundStyle(tint).accessibilityHidden(true)
            Text(banner.message).font(.lfCallout).foregroundStyle(Color.lfInk)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Color.lfInkMuted)
                    .frame(width: LeafySpacing.target, height: LeafySpacing.target)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Dismiss")
        }
        .padding(LeafySpacing.m)
        .background(Color.lfSurface3, in: RoundedRectangle(cornerRadius: LeafyRadius.control, style: .continuous))
        .padding(.horizontal, LeafySpacing.l)
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch banner.kind {
        case .info: return "info.circle"
        case .success: return "checkmark.circle"
        case .error: return "exclamationmark.triangle"
        }
    }

    private var tint: Color {
        switch banner.kind {
        case .info: return .lfInfo
        case .success: return .lfAccent
        case .error: return .lfWarn
        }
    }
}

extension View {
    /// Standard screen background: near-black (dark) or paper (light).
    func leafyScreenBackground() -> some View {
        background(Color.lfBg.ignoresSafeArea())
    }

    /// Light haptic for confirmations, respecting the setting.
    @MainActor
    func leafyHaptic<T: Equatable>(_ trigger: T) -> some View {
        sensoryFeedback(.success, trigger: trigger) { _, _ in AppSettings.shared.haptics }
    }
}
