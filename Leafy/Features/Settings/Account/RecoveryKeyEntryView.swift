import LeafySync
import SwiftUI

/// New device: type the recovery key (auto-grouped as you type) or scan its QR code from another screen.
struct RecoveryKeyEntryView: View {
    var sync: SyncService
    @State private var text = ""
    @State private var error: String?
    @State private var isScanning = false
    @FocusState private var isFocused: Bool

    private var count: Int { RecoveryKey.enteredCharacterCount(text) }
    private var isComplete: Bool { count == RecoveryKey.characterCount }

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.m) {
            Text("This account already syncs from another device. To unlock it here, enter or scan the recovery key you saved.")
                .font(.lfBody)
                .foregroundStyle(Color.lfInkMuted)
                .fixedSize(horizontal: false, vertical: true)

            TextField("XXXX-XXXX-XXXX-…", text: $text, axis: .vertical)
                .font(.system(.title3, design: .monospaced).weight(.medium))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .lineLimit(2...5)
                .focused($isFocused)
                .accountFieldStyle()
                .padding(.vertical, 0)
                .onChange(of: text) { _, newValue in
                    let formatted = RecoveryKey.formatForEntry(newValue)
                    if formatted != newValue { text = formatted }
                    error = nil
                }
                .accessibilityLabel("Recovery key")
                .accessibilityValue("\(count) of \(RecoveryKey.characterCount) characters")

            Text("\(count) of \(RecoveryKey.characterCount) characters")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(isComplete ? Color.lfAccent : Color.lfInkFaint)
                .accessibilityHidden(true)

            if let error {
                AccountInlineMessage(text: error, kind: .warning)
            }

            Button {
                unlock(text)
            } label: {
                if sync.isBusy { ProgressView().tint(Color.lfAccentInk) } else { Text("Unlock") }
            }
            .buttonStyle(.leafyPrimary)
            .disabled(!isComplete || sync.isBusy)

            Button {
                isFocused = false
                isScanning = true
            } label: {
                Label("Scan the QR code", systemImage: "qrcode.viewfinder")
            }
            .buttonStyle(.leafyGhost)
            .accessibilityHint("Uses the camera to read the recovery key shown on your other device.")

            Text("Lost it? On a device that's still signed in, open Account & sync and create a new recovery key.")
                .font(.footnote)
                .foregroundStyle(Color.lfInkFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .sheet(isPresented: $isScanning) {
            RecoveryKeyScanSheet { scanned in
                isScanning = false
                text = RecoveryKey.formatForEntry(scanned)
                unlock(scanned)
            }
        }
    }

    private func unlock(_ candidate: String) {
        guard !sync.isBusy else { return }
        Task {
            do {
                try await sync.unlock(withRecoveryKey: candidate)
                error = nil
            } catch {
                self.error = SyncErrorText.message(for: error)
            }
        }
    }
}
