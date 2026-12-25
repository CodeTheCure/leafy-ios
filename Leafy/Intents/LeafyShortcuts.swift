import AppIntents

/// Siri phrases and Spotlight / Shortcuts tiles. Every phrase names the app, as Siri requires.
struct LeafyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TalkToLeafyIntent(),
            phrases: [
                "Talk to \(.applicationName)",
                "Hey \(.applicationName)",
                "Open \(.applicationName) and listen",
                "Ask \(.applicationName)",
            ],
            shortTitle: "Talk to Leafy",
            systemImageName: "mic.fill")
        AppShortcut(
            intent: LogSymptomIntent(),
            phrases: [
                "Log a symptom in \(.applicationName)",
                "Add a symptom to \(.applicationName)",
                "Tell \(.applicationName) how I feel",
            ],
            shortTitle: "Log a symptom",
            systemImageName: "heart.text.square")
        AppShortcut(
            intent: LogDoseIntent(),
            phrases: [
                "I took my medicine in \(.applicationName)",
                "I took my \(\.$medication) in \(.applicationName)",
                "Log a dose in \(.applicationName)",
                "Mark my \(\.$medication) taken in \(.applicationName)",
            ],
            shortTitle: "Log a dose",
            systemImageName: "pills.fill")
        AppShortcut(
            intent: WhatsNextIntent(),
            phrases: [
                "What's next in \(.applicationName)",
                "What's next on \(.applicationName)",
                "Ask \(.applicationName) what's next",
            ],
            shortTitle: "What's next",
            systemImageName: "calendar")
        AppShortcut(
            intent: AddNoteIntent(),
            phrases: [
                "Add a note in \(.applicationName)",
                "Make a note in \(.applicationName)",
            ],
            shortTitle: "Add a note",
            systemImageName: "note.text")
    }

    static let shortcutTileColor: ShortcutTileColor = .lime
}
