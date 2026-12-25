import SwiftUI

/// Previews for Chat, Notes, Memory, Onboarding and Settings: an in-memory store with sample data.
enum NotesPreview {
    @MainActor
    static func store() -> LeafyStore {
        let store = LeafyStore(inMemory: true)
        SampleData.seed(store)
        return store
    }
}

extension View {
    /// Injects a seeded in-memory store plus the shared app model and settings (previews only).
    @MainActor
    func notesPreviewEnvironment(_ store: LeafyStore? = nil) -> some View {
        environment(store ?? NotesPreview.store())
            .environment(AppModel.shared)
            .environment(AppSettings.shared)
            .preferredColorScheme(.dark)
    }
}
