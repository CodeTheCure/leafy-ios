import Foundation

/// Apps Leafy may open, by URL scheme. Only these — the app's Info.plist lists the same schemes in
/// `LSApplicationQueriesSchemes`, and anything else is refused.
public struct AssistantKnownApp: Hashable, Sendable, Identifiable {
    public var key: String
    public var name: String
    /// e.g. `calshow://`.
    public var url: String
    public var aliases: [String]
    public var id: String { key }
}

public enum AssistantKnownApps {
    public static let all: [AssistantKnownApp] = [
        AssistantKnownApp(key: "calendar", name: "Calendar", url: "calshow://",
                          aliases: ["calendar", "calendars", "apple calendar", "my calendar"]),
        AssistantKnownApp(key: "reminders", name: "Reminders", url: "x-apple-reminderkit://",
                          aliases: ["reminders", "apple reminders"]),
        AssistantKnownApp(key: "notes", name: "Notes", url: "mobilenotes://", aliases: ["notes", "apple notes"]),
        AssistantKnownApp(key: "music", name: "Music", url: "music://", aliases: ["music", "apple music"]),
        AssistantKnownApp(key: "shortcuts", name: "Shortcuts", url: "shortcuts://", aliases: ["shortcuts"]),
        AssistantKnownApp(key: "photos", name: "Photos", url: "photos-redirect://",
                          aliases: ["photos", "pictures", "camera roll", "photo library"]),
        AssistantKnownApp(key: "maps", name: "Maps", url: "maps://", aliases: ["maps", "apple maps", "map"]),
        AssistantKnownApp(key: "google-maps", name: "Google Maps", url: "comgooglemaps://", aliases: ["google maps"]),
        AssistantKnownApp(key: "youtube", name: "YouTube", url: "youtube://", aliases: ["youtube", "you tube"]),
        AssistantKnownApp(key: "spotify", name: "Spotify", url: "spotify://", aliases: ["spotify"]),
        AssistantKnownApp(key: "whatsapp", name: "WhatsApp", url: "whatsapp://",
                          aliases: ["whatsapp", "whats app", "what's app"]),
        AssistantKnownApp(key: "zoom", name: "Zoom", url: "zoomus://", aliases: ["zoom"]),
        AssistantKnownApp(key: "mychart", name: "MyChart", url: "mychart://", aliases: ["mychart", "my chart", "chart"]),
    ]

    public static var keys: [String] { all.map(\.key) }

    public static func app(key: String) -> AssistantKnownApp? {
        all.first { $0.key == key }
    }

    /// The app for a spoken name ("the music app", "YouTube"), or nil when it isn't a known app.
    public static func resolve(_ spoken: String) -> AssistantKnownApp? {
        var name = spoken.lowercased().collapsedSpaces
        for suffix in [" application", " app"] where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        for prefix in ["the ", "my "] where name.hasPrefix(prefix) && !all.contains(where: { $0.aliases.contains(name) }) {
            name = String(name.dropFirst(prefix.count))
        }
        return all.first { $0.key == name || $0.aliases.contains(name) || $0.name.lowercased() == name }
    }
}
