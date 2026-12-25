import UIKit
import UniformTypeIdentifiers

/// Copying something that shouldn't travel: a recovery key or a health summary.
enum PrivateClipboard {
    /// Copies to this iPhone only (no Universal Clipboard); clears itself after 10 minutes.
    static let lifetime: TimeInterval = 10 * 60

    @MainActor
    static func copy(_ text: String) {
        UIPasteboard.general.setItems([[UTType.plainText.identifier: text]],
                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(lifetime)])
    }
}
