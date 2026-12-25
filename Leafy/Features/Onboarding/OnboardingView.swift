import LeafyCore
import SwiftUI

/// The onboarding steps, in order. Optional steps can be skipped; nothing is timed.
enum OnboardingStep: Int, CaseIterable, Identifiable {
    case welcome, name, listening, notifications, ai, sync, tryIt, done

    var id: Int { rawValue }

    var isOptional: Bool {
        switch self {
        case .name, .listening, .notifications, .sync, .tryIt: return true
        case .welcome, .ai, .done: return false
        }
    }

    /// The steps to show. Sync is left out when it isn't set up, because nobody could use it.
    static func shown(syncIsSetUp: Bool) -> [OnboardingStep] {
        allCases.filter { $0 != .sync || syncIsSetUp }
    }

    func next(in steps: [OnboardingStep]) -> OnboardingStep? { steps.first { $0.rawValue > rawValue } }
    func previous(in steps: [OnboardingStep]) -> OnboardingStep? { steps.last { $0.rawValue < rawValue } }
}

/// Full-screen first-run flow: Leafy waves → name → microphone + speech → notifications → AI →
/// optional sign-in → try "Hey, log a headache" → done. Shown until `onboardingDone`.
struct OnboardingView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var step: OnboardingStep = .welcome
    @State private var movingForward = true

    private var reduceMotion: Bool { systemReduceMotion || settings.reduceMotion }
    private var steps: [OnboardingStep] { OnboardingStep.shown(syncIsSetUp: SyncService.shared.isConfigured) }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ZStack {
                stepView(step)
                    .id(step)
                    .transition(transition)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .leafyScreenBackground()
        .animation(LeafyMotion.standard(reduceMotion: reduceMotion), value: step)
        .preferredColorScheme(settings.theme.colorScheme)
    }

    private static let sideWidth: CGFloat = 96

    private var topBar: some View {
        HStack {
            Group {
                if let previous = step.previous(in: steps), step != .done {
                    Button {
                        go(to: previous, forward: false)
                    } label: {
                        Label("Back", systemImage: "chevron.left")
                            .labelStyle(.titleAndIcon)
                            .frame(minWidth: LeafySpacing.target, minHeight: LeafySpacing.target)
                    }
                    .accessibilityLabel("Back")
                } else {
                    Color.clear.frame(width: LeafySpacing.target, height: LeafySpacing.target)
                }
            }
            .fixedSize()
            .frame(minWidth: Self.sideWidth, alignment: .leading)
            Spacer()
            // At the largest text sizes the words need the room more than the dots do.
            ViewThatFits(in: .horizontal) {
                OnboardingProgressDots(current: steps.firstIndex(of: step) ?? 0, total: steps.count)
                Color.clear.frame(width: 0, height: 0)
            }
            Spacer()
            Group {
                if step.isOptional, let next = step.next(in: steps) {
                    Button("Skip") { go(to: next, forward: true) }
                        .buttonStyle(TextLinkButtonStyle(color: .lfInkMuted))
                        .accessibilityHint("Skips this step. You can change it later in Settings.")
                } else {
                    Color.clear.frame(width: LeafySpacing.target, height: LeafySpacing.target)
                }
            }
            .fixedSize()
            .frame(minWidth: Self.sideWidth, alignment: .trailing)
        }
        .font(.lfBody)
        .tint(Color.lfInkMuted)
        .padding(.horizontal, LeafySpacing.l)
        .padding(.top, LeafySpacing.s)
    }

    @ViewBuilder
    private func stepView(_ step: OnboardingStep) -> some View {
        switch step {
        case .welcome: OnboardingWelcomeStep(next: advance)
        case .name: OnboardingNameStep(next: advance)
        case .listening: OnboardingListeningStep(next: advance)
        case .notifications: OnboardingNotificationsStep(next: advance)
        case .ai: OnboardingAIStep(next: advance)
        case .sync: OnboardingSyncStep(next: advance)
        case .tryIt: OnboardingTryStep(next: advance)
        case .done: OnboardingDoneStep { settings.onboardingDone = true }
        }
    }

    private var transition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(insertion: .move(edge: movingForward ? .trailing : .leading).combined(with: .opacity),
                           removal: .opacity)
    }

    private func advance() {
        guard let next = step.next(in: steps) else { return }
        go(to: next, forward: true)
    }

    private func go(to target: OnboardingStep, forward: Bool) {
        movingForward = forward
        step = target
    }
}

/// Small dots showing where you are (with a spoken "Step 3 of 8").
struct OnboardingProgressDots: View {
    var current: Int
    var total: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<total, id: \.self) { index in
                Capsule()
                    .fill(index == current ? Color.lfAccent : (index < current ? Color.lfInkMuted : Color.lfInkGhost))
                    .frame(width: index == current ? 18 : 7, height: 7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of \(total)")
    }
}

/// Shared step layout: scrollable content (works at every text size), actions pinned below.
struct OnboardingStepLayout<Content: View, Actions: View>: View {
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LeafySpacing.l) { content }
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, LeafySpacing.xl)
                .padding(.top, LeafySpacing.xl)
                .padding(.bottom, LeafySpacing.l)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: LeafySpacing.s) { actions }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, LeafySpacing.xl)
                .padding(.vertical, LeafySpacing.l)
                .background(Color.lfBg)
        }
    }
}

#Preview {
    OnboardingView().notesPreviewEnvironment()
}
