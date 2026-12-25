import Foundation

/// The App Group shared by the app and its widget extension (widget snapshot, intent inbox).
enum AppGroup {
    static let identifier = "group.org.codethecure.leafy"

    /// Shared container, falling back to the app's own Application Support when the group
    /// entitlement is unavailable (e.g. unsigned simulator builds).
    static var containerURL: URL {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
            return url
        }
        let fallback = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LeafyShared", isDirectory: true)
        try? FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
        return fallback
    }

    /// Shared defaults (falls back to standard defaults without the entitlement).
    static var defaults: UserDefaults {
        UserDefaults(suiteName: identifier) ?? .standard
    }
}
