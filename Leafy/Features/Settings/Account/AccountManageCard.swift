import SwiftUI

/// Signed-in account: who, AI key sharing, a new recovery key, sign out, forget this device.
struct AccountManageCard: View {
    var sync: SyncService
    @Bindable var settings: AppSettings
    @State private var isConfirmingNewKey = false
    @State private var isConfirmingSignOut = false
    @State private var isConfirmingForget = false
    @State private var keyError: String?
    @State private var isConfirmingDelete = false
    @State private var deleteError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.xl) {
            if let account = sync.account {
                LeafyCard {
                    SectionHeader(title: "Account")
                    LeafyRow(systemImage: account.method?.systemImage ?? "person.crop.circle", tint: .lfAccent,
                             title: account.email ?? "Your account", subtitle: account.summary)
                        .accessibilityElement(children: .combine)
                }
            }

            LeafyCard {
                Toggle(isOn: $settings.syncAIKeys) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Use my AI keys on my other devices")
                            .font(.lfBody)
                            .foregroundStyle(Color.lfInk)
                        Text("Your Claude and Groq keys sync end-to-end encrypted, like everything else. Turn this off to stop sharing them.")
                            .font(.footnote)
                            .foregroundStyle(Color.lfInkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Color.lfAccent)
                .frame(minHeight: LeafySpacing.target)
                .onChange(of: settings.syncAIKeys) { _, _ in sync.aiKeySharingChanged() }
            }

            if sync.isReady {
                recoveryKeyCard
            }

            signOutCard

            deleteCard
        }
        .confirmationDialog("Create a new recovery key?", isPresented: $isConfirmingNewKey, titleVisibility: .visible) {
            Button("Create a new key") { createNewKey() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your current recovery key will stop working. You'll see the new one once, so be ready to save it.")
        }
        .confirmationDialog("Sign out?", isPresented: $isConfirmingSignOut, titleVisibility: .visible) {
            Button("Sign out") { Task { await sync.signOut(forgetDevice: false) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Everything stays on this iPhone. Sync stops until you sign in again.")
        }
        .confirmationDialog("Delete your account?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete my account and synced data", role: .destructive) { deleteAccount() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your account and everything synced to it will be deleted for good, and your other devices will stop syncing. What's on this iPhone and your other devices stays there.")
        }
        .confirmationDialog("Forget this device?", isPresented: $isConfirmingForget, titleVisibility: .visible) {
            Button("Forget this device", role: .destructive) { Task { await sync.signOut(forgetDevice: true) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leafy signs out and removes this iPhone's encryption key. Your data stays on this iPhone unless you delete it in Privacy. To sync here again, you'll need your recovery key.")
        }
    }

    private var recoveryKeyCard: some View {
        LeafyCard {
            SectionHeader(title: "Recovery key",
                          subtitle: "Leafy shows your recovery key only once, when it's made. If you've lost it, make a new one while this iPhone is signed in.")
            if let keyError {
                AccountInlineMessage(text: keyError, kind: .warning)
            }
            Button {
                isConfirmingNewKey = true
            } label: {
                if sync.isBusy { ProgressView() } else { Label("Create a new recovery key", systemImage: "key") }
            }
            .buttonStyle(.leafyGhost)
            .disabled(sync.isBusy)
        }
    }

    private var signOutCard: some View {
        LeafyCard {
            Button {
                isConfirmingSignOut = true
            } label: {
                Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right")
            }
            .buttonStyle(.leafyGhost)
            .disabled(sync.isBusy)

            Button {
                isConfirmingForget = true
            } label: {
                Label("Forget this device", systemImage: "iphone.slash")
            }
            .buttonStyle(.leafyDanger)
            .disabled(sync.isBusy)
            .accessibilityHint("Signs out and removes the encryption key from this iPhone. Your data stays here.")
        }
    }

    private var deleteCard: some View {
        LeafyCard {
            if let deleteError {
                AccountInlineMessage(text: deleteError, kind: .warning)
            }
            Button {
                isConfirmingDelete = true
            } label: {
                Label("Delete my account and synced data", systemImage: "person.crop.circle.badge.xmark")
            }
            .buttonStyle(.leafyDanger)
            .disabled(sync.isBusy)
        }
    }

    private func deleteAccount() {
        deleteError = nil
        Task {
            do {
                try await sync.deleteAccount()
            } catch {
                deleteError = "Your account wasn't deleted. Check your connection and try again."
            }
        }
    }

    private func createNewKey() {
        keyError = nil
        Task {
            do {
                try await sync.createNewRecoveryKey()
            } catch {
                keyError = SyncErrorText.message(for: error)
            }
        }
    }
}
