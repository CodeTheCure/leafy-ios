import SwiftUI

/// Shown when the data on this iPhone came from another account. Nothing syncs until one is chosen.
struct AccountChoiceCard: View {
    var sync: SyncService
    @State private var isConfirmingFresh = false

    var body: some View {
        LeafyCard {
            SectionHeader(title: "This iPhone has data from another account")
            Text("Nothing has been sent or changed yet. What would you like to do?")
                .font(.lfBody)
                .foregroundStyle(Color.lfInkMuted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Add what's on this iPhone to this account") {
                Task { await sync.addLocalDataToAccount() }
            }
            .buttonStyle(.leafyPrimary)
            Button("Start fresh with this account's data") { isConfirmingFresh = true }
                .buttonStyle(.leafyGhost)
            Button("Cancel and sign out") {
                Task { await sync.signOut(forgetDevice: false) }
            }
            .buttonStyle(.leafyGhost)
        }
        .disabled(sync.isBusy)
        .confirmationDialog("Remove what's on this iPhone?", isPresented: $isConfirmingFresh, titleVisibility: .visible) {
            Button("Remove it and start fresh", role: .destructive) {
                Task { await sync.startFreshWithAccount() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The notes, journal, chats, documents and AI keys on this iPhone will be deleted. Anything that was never synced is gone for good. To keep a copy, export it in Privacy first.")
        }
    }
}
