import SwiftUI

/// Plain-language wording for each sync state.
struct AccountStatusPresentation: Equatable {
    var systemImage: String
    var tint: Color
    var title: String
    var detail: String
    var isWorking = false

    @MainActor
    init(sync: SyncService, now: Date = Date()) {
        switch sync.status {
        case .notConfigured:
            self.init(systemImage: "icloud.slash", tint: .lfInkMuted, title: "Sync is off",
                      detail: "Sync isn't available yet. Everything stays on this iPhone.")
        case .signedOut:
            self.init(systemImage: "icloud.slash", tint: .lfInkMuted, title: "Not signed in",
                      detail: "Everything stays on this iPhone. Sign in to keep your devices in step.")
        case .needsRecoveryKey:
            self.init(systemImage: "key", tint: .lfWarn, title: "Needs your recovery key",
                      detail: "Enter or scan the recovery key you saved when you set up sync.")
        case .needsAccountChoice:
            self.init(systemImage: "person.2", tint: .lfWarn, title: "Choose what to sync",
                      detail: "This iPhone has data from another account. Sync waits for your choice.")
        case .needsKeyConfirmation:
            self.init(systemImage: "key", tint: .lfWarn, title: "Save your recovery key",
                      detail: "Sync starts after you save it. Nothing has been sent yet.")
        case .syncing:
            self.init(systemImage: "arrow.triangle.2.circlepath.icloud", tint: .lfAccent, title: "Syncing",
                      detail: "Your data is encrypted on this iPhone before it leaves.", isWorking: true)
        case .idle(let lastSync):
            self.init(systemImage: "checkmark.icloud", tint: .lfAccent, title: "Sync is on",
                      detail: Self.lastSyncText(lastSync, now: now))
        case .error(let message):
            let offline = message == SyncErrorText.offline
            self.init(systemImage: offline ? "wifi.slash" : "exclamationmark.icloud", tint: .lfWarn,
                      title: offline ? "Offline" : "Sync paused", detail: message)
        }
    }

    init(systemImage: String, tint: Color, title: String, detail: String, isWorking: Bool = false) {
        self.systemImage = systemImage
        self.tint = tint
        self.title = title
        self.detail = detail
        self.isWorking = isWorking
    }

    static func lastSyncText(_ date: Date?, now: Date) -> String {
        guard let date else { return "Waiting for the first sync." }
        if now.timeIntervalSince(date) < 60 { return "Last synced just now." }
        return "Last synced \(date.formatted(.relative(presentation: .named, unitsStyle: .wide)))."
    }

    static func localOnlyText(_ count: Int) -> String? {
        switch count {
        case ..<1: return nil
        case 1: return "1 item is too long to sync. It stays on this iPhone."
        default: return "\(count) items are too long to sync. They stay on this iPhone."
        }
    }

    static func pendingText(_ count: Int) -> String? {
        switch count {
        case ..<1: return nil
        case 1: return "1 change waiting to sync."
        default: return "\(count) changes waiting to sync."
        }
    }
}

/// Top of Account & sync: where sync stands, in words, plus "Sync now".
struct AccountStatusCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var sync: SyncService

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let presentation = AccountStatusPresentation(sync: sync, now: context.date)
            LeafyCard {
                HStack(alignment: .top, spacing: LeafySpacing.m) {
                    statusIcon(presentation)
                    VStack(alignment: .leading, spacing: LeafySpacing.xs) {
                        Text(presentation.title)
                            .font(.lfHeadline)
                            .foregroundStyle(Color.lfInk)
                        Text(presentation.detail)
                            .font(.lfCallout)
                            .foregroundStyle(Color.lfInkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                        if sync.isReady, let kept = AccountStatusPresentation.localOnlyText(sync.localOnlyCount) {
                            Text(kept)
                                .font(.footnote)
                                .foregroundStyle(Color.lfInkFaint)
                        }
                        if sync.isReady, let pending = AccountStatusPresentation.pendingText(sync.pendingCount) {
                            Text(pending)
                                .font(.footnote)
                                .foregroundStyle(Color.lfInkFaint)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)

                if showsSyncButton {
                    Button {
                        Task { await sync.retry() }
                    } label: {
                        Label(buttonTitle(presentation), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.leafy(.ghost))
                    .disabled(presentation.isWorking)
                    .accessibilityHint("Uploads your changes and checks for changes from your other devices.")
                }
            }
        }
    }

    /// "Sync now" once ready; "Try again" when signing in worked but key setup didn't finish.
    private var showsSyncButton: Bool {
        if sync.isReady { return true }
        if case .error = sync.status { return sync.isSignedIn }
        return false
    }

    private func buttonTitle(_ presentation: AccountStatusPresentation) -> String {
        if presentation.isWorking { return "Syncing" }
        return sync.isReady ? "Sync now" : "Try again"
    }

    @ViewBuilder
    private func statusIcon(_ presentation: AccountStatusPresentation) -> some View {
        let icon = Image(systemName: presentation.systemImage)
            .font(.title3.weight(.medium))
            .foregroundStyle(presentation.tint)
            .frame(width: 40, height: 40)
            .background(presentation.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: LeafyRadius.chip, style: .continuous))
            .accessibilityHidden(true)
        if presentation.isWorking && !reduceMotion && !AppSettings.shared.reduceMotion {
            icon.symbolEffect(.pulse, options: .repeating)
        } else {
            icon
        }
    }
}
