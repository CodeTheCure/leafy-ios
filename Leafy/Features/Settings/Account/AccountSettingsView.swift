import LeafySync
import SwiftUI

/// Settings → Account & sync: status, sign in (Apple / Google / email code), recovery key (save,
/// enter, scan, create new), "Use my AI keys on my other devices", sign out / forget this device.
struct AccountSettingsView: View {
    @State private var sync = SyncService.shared
    @State private var settings = AppSettings.shared
    @State private var walkthroughKey: RecoveryKeyItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LeafySpacing.xl) {
                AccountStatusCard(sync: sync)
                content
            }
            .padding(.horizontal, LeafySpacing.l)
            .padding(.vertical, LeafySpacing.l)
            .animation(LeafyMotion.reduced, value: sync.status)
        }
        .leafyScreenBackground()
        .navigationTitle("Account & sync")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $walkthroughKey) { item in
            RecoveryKeyWalkthroughSheet(sync: sync, key: item.key)
        }
        .onAppear(perform: presentPendingKey)
        .onChange(of: sync.recoveryKeyToSave) { _, _ in presentPendingKey() }
    }

    @ViewBuilder
    private var content: some View {
        if !sync.isConfigured {
            AccountNotConfiguredNote()
        } else if !sync.isSignedIn {
            LeafyCard {
                SectionHeader(title: "Sign in to sync", subtitle: "Keep Leafy in step on your iPhone, iPad and Mac.")
                AccountSignInPanel(sync: sync)
            }
        } else {
            if sync.status == .needsAccountChoice {
                AccountChoiceCard(sync: sync)
            }
            if sync.status == .needsRecoveryKey {
                LeafyCard {
                    SectionHeader(title: "Unlock sync on this iPhone")
                    RecoveryKeyEntryView(sync: sync)
                }
            }
            if let pending = sync.recoveryKeyToSave {
                pendingKeyCard(pending)
            }
            AccountManageCard(sync: sync, settings: settings)
        }
    }

    private func pendingKeyCard(_ key: RecoveryKey) -> some View {
        LeafyCard(tone: .lfAccentSoft) {
            HStack(alignment: .top, spacing: LeafySpacing.m) {
                IconChip(systemName: "key.fill", tint: .lfAccent)
                VStack(alignment: .leading, spacing: LeafySpacing.xs) {
                    Text("Save your recovery key")
                        .font(.lfHeadline)
                        .foregroundStyle(Color.lfInk)
                    Text(sync.status == .needsKeyConfirmation
                        ? "Sync starts after you save it. You'll need it to use sync on a new device."
                        : "You'll need it to use sync on a new device. Leafy keeps it here until you've saved it.")
                        .font(.lfCallout)
                        .foregroundStyle(Color.lfInkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            Button("Save it now") { walkthroughKey = RecoveryKeyItem(key: key) }
                .buttonStyle(.leafyPrimary)
        }
    }

    private func presentPendingKey() {
        guard let key = sync.recoveryKeyToSave, walkthroughKey == nil else { return }
        walkthroughKey = RecoveryKeyItem(key: key)
    }
}

/// Identifiable wrapper so the walkthrough can be a `.sheet(item:)`.
struct RecoveryKeyItem: Identifiable, Equatable {
    var key: RecoveryKey
    var id: String { key.compactText }
}

/// Honest note when this build has no Supabase keys.
struct AccountNotConfiguredNote: View {
    var body: some View {
        LeafyCard {
            LeafyRow(systemImage: "iphone", tint: .lfAccent, title: "Leafy works fully without an account",
                     subtitle: "Notes, your journal, reminders and the assistant all run on this iPhone.")
        }
    }
}

#Preview {
    NavigationStack { AccountSettingsView() }
        .preferredColorScheme(.dark)
}
