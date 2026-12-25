import SwiftUI

/// Shown instead of the app while the saved data can't be opened. Carrying on with an empty app
/// would look as if everything was gone, and whatever was added would vanish.
struct StorageProblemView: View {
    @Environment(LeafyStore.self) private var store
    @State private var didRetry = false

    var body: some View {
        ScrollView {
            VStack(spacing: LeafySpacing.l) {
                LeafySpriteView(mood: .caring)
                Text("Leafy can't open your saved data right now")
                    .font(.lfTitle)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text("Your data is still on this iPhone. Please don't delete the app. Try again, or restart your iPhone and open Leafy once more.")
                    .foregroundStyle(Color.lfInkMuted)
                    .multilineTextAlignment(.center)
                Button("Try again") {
                    if store.reopenIfNeeded() { SyncService.shared.start(store: store) } else { didRetry = true }
                }
                .buttonStyle(.leafyPrimary)
                if didRetry {
                    Text("That didn't work yet. Restarting your iPhone usually helps.")
                        .foregroundStyle(Color.lfInkMuted)
                        .multilineTextAlignment(.center)
                }
                Text("If you need help with your medicines or feel unwell, contact your care team.")
                    .font(.footnote)
                    .foregroundStyle(Color.lfInkMuted)
                    .multilineTextAlignment(.center)
            }
            .padding(LeafySpacing.l)
            .frame(maxWidth: .infinity)
        }
        .background(Color.lfBg)
    }
}
