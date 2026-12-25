import LeafySync
import SwiftUI

/// Compact sign-in + recovery-key flow for onboarding (the host screen supplies the headline and
/// scrolling). Calls `onFinish` when done or skipped.
struct SyncSetupView: View {
    var onFinish: () -> Void
    @State private var sync = SyncService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.l) {
            step
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(LeafyMotion.reduced, value: sync.status)
    }

    @ViewBuilder
    private var step: some View {
        if !sync.isConfigured {
            AccountInlineMessage(text: "Sync isn't available yet. Everything stays on this iPhone.", kind: .info)
            Button("Continue", action: onFinish)
                .buttonStyle(.leafyPrimary)
        } else if !sync.isSignedIn {
            AccountSignInPanel(sync: sync)
            notNowButton
        } else if sync.status == .needsAccountChoice {
            AccountChoiceCard(sync: sync)
            notNowButton
        } else if let key = sync.recoveryKeyToSave {
            RecoveryKeyWalkthroughView(key: key, onSaved: {
                sync.confirmRecoveryKeySaved()
                onFinish()
            }, onLater: onFinish)
        } else if sync.status == .needsRecoveryKey {
            RecoveryKeyEntryView(sync: sync)
            notNowButton
        } else if sync.isReady {
            AccountInlineMessage(text: sync.account?.summary ?? "Signed in", kind: .success)
            Text("Leafy will keep your devices in step in the background.")
                .font(.lfCallout)
                .foregroundStyle(Color.lfInkMuted)
            Button("Continue", action: onFinish)
                .buttonStyle(.leafyPrimary)
        } else {
            AccountStatusCard(sync: sync)
            notNowButton
        }
    }

    private var notNowButton: some View {
        Button("Not now", action: onFinish)
            .buttonStyle(.leafyGhost)
            .accessibilityHint("Skips sync. You can turn it on later in Settings.")
    }
}

#Preview {
    ScrollView { SyncSetupView(onFinish: {}).padding() }
        .leafyScreenBackground()
        .preferredColorScheme(.dark)
}
