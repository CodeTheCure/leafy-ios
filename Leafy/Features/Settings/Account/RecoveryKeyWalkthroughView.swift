import LeafySync
import SwiftUI
import UniformTypeIdentifiers

/// Shown once when a recovery key is created: Leafy explains why it matters, shows the key (text and
/// QR), offers copy / save to Files / print, and asks for "I've saved it".
struct RecoveryKeyWalkthroughView: View {
    var key: RecoveryKey
    /// Called after "I've saved it".
    var onSaved: () -> Void
    /// Optional "Later" (the key stays waiting on this iPhone until confirmed).
    var onLater: (() -> Void)?

    @State private var step: Step = .why
    @State private var isExporting = false
    @State private var feedback: String?
    @State private var isConfirming = false

    private enum Step { case why, key }

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.l) {
            switch step {
            case .why: whyStep
            case .key: keyStep
            }
        }
        .fileExporter(isPresented: $isExporting, document: RecoveryKeyTextDocument(key: key), contentType: .plainText,
                      defaultFilename: "Leafy recovery key") { result in
            switch result {
            case .success: feedback = "Saved to Files."
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { feedback = "That didn't save. Try again, or copy the key instead." }
            }
        }
        .confirmationDialog("Have you saved your recovery key?", isPresented: $isConfirming, titleVisibility: .visible) {
            Button("Yes, I've saved it") { onSaved() }
            Button("Not yet", role: .cancel) {}
        } message: {
            Text("Leafy won't show this key again. You'll need it to use sync on a new device.")
        }
    }

    // MARK: Step 1 — why

    private var whyStep: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.l) {
            HStack(alignment: .center, spacing: LeafySpacing.m) {
                LeafyPixelImage(pose: "peek-curious", scale: 3)
                    .accessibilityHidden(true)
                TwoBeatHeadline(first: "Your recovery key.", second: "Keep it safe.")
            }
            VStack(alignment: .leading, spacing: LeafySpacing.m) {
                reason("key", "This key unlocks your data on a new device.")
                reason("lock.shield", "Your data is encrypted with it, so nobody else can read it — not even us.")
                reason("exclamationmark.triangle", "We can't recover it for you. If you lose it, you'll need a new one from a device that's still signed in.")
            }
            Button("Show my recovery key") {
                withAnimation(LeafyMotion.reduced) { step = .key }
            }
            .buttonStyle(.leafyPrimary)
            if let onLater {
                Button("Later", action: onLater)
                    .buttonStyle(.leafyGhost)
                    .accessibilityHint("Leafy keeps the key waiting on this iPhone until you save it.")
            }
        }
    }

    private func reason(_ systemImage: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: LeafySpacing.m) {
            IconChip(systemName: systemImage, tint: .lfAccent)
            Text(text)
                .font(.lfBody)
                .foregroundStyle(Color.lfInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Step 2 — the key

    private var keyStep: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.l) {
            Text("Save this key somewhere safe and private, like a password manager or a printed page at home.")
                .font(.lfBody)
                .foregroundStyle(Color.lfInkMuted)
                .fixedSize(horizontal: false, vertical: true)
            RecoveryKeyTextView(key: key)
            HStack {
                Spacer()
                RecoveryKeyQRView(key: key, size: 200)
                Spacer()
            }
            Text("On your other device, open Leafy → Settings → Account & sync and scan this code, or type the key.")
                .font(.footnote)
                .foregroundStyle(Color.lfInkFaint)
                .fixedSize(horizontal: false, vertical: true)
            saveActions
            if let feedback {
                AccountInlineMessage(text: feedback, kind: .success)
            }
            Button("I've saved it") { isConfirming = true }
                .buttonStyle(.leafyPrimary)
            if let onLater {
                Button("Later", action: onLater)
                    .buttonStyle(.leafyGhost)
            }
        }
    }

    private var saveActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: LeafySpacing.s) { saveButtons }
            VStack(alignment: .leading, spacing: LeafySpacing.s) { saveButtons }
        }
    }

    @ViewBuilder
    private var saveButtons: some View {
        Button {
            PrivateClipboard.copy(key.text)
            feedback = "Copied. It stays on the clipboard for 10 minutes."
        } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }
        .buttonStyle(ChipButtonStyle())
        Button {
            isExporting = true
        } label: {
            Label("Save to Files", systemImage: "folder")
        }
        .buttonStyle(ChipButtonStyle())
        if RecoveryKeyPrinter.isAvailable {
            Button {
                RecoveryKeyPrinter.print(key)
            } label: {
                Label("Print", systemImage: "printer")
            }
            .buttonStyle(ChipButtonStyle())
        }
    }
}

/// The walkthrough as a sheet (Settings): can't be swiped away by accident.
struct RecoveryKeyWalkthroughSheet: View {
    var sync: SyncService
    var key: RecoveryKey
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                RecoveryKeyWalkthroughView(key: key, onSaved: {
                    sync.confirmRecoveryKeySaved()
                    dismiss()
                }, onLater: { dismiss() })
                .padding(LeafySpacing.l)
            }
            .leafyScreenBackground()
            .navigationTitle("Recovery key")
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
    }
}
