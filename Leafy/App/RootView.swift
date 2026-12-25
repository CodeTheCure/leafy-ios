import LeafyCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.dynamicTypeSize) private var systemTypeSize
    @State private var showWidgetGallery = WidgetGalleryLaunch.isRequested

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            TodayView()
                .id(model.dataGeneration)
                .tabItem { Label(AppTab.today.title, systemImage: AppTab.today.systemImage) }
                .tag(AppTab.today)
            JournalView()
                .id(model.dataGeneration)
                .tabItem { Label(AppTab.journal.title, systemImage: AppTab.journal.systemImage) }
                .tag(AppTab.journal)
            ChatView()
                .id(model.dataGeneration)
                .tabItem { Label(AppTab.chat.title, systemImage: AppTab.chat.systemImage) }
                .tag(AppTab.chat)
            NotesView()
                .id(model.dataGeneration)
                .tabItem { Label(AppTab.notes.title, systemImage: AppTab.notes.systemImage) }
                .tag(AppTab.notes)
            SettingsView()
                .tabItem { Label(AppTab.settings.title, systemImage: AppTab.settings.systemImage) }
                .tag(AppTab.settings)
        }
        .tint(Color.lfAccent)
        .leafyAssistantSheet(host: nil)
        .fullScreenCover(isPresented: Binding(get: { !settings.onboardingDone }, set: { settings.onboardingDone = !$0 })) {
            OnboardingView()
                .leafySheetRoot()
        }
        .sheet(isPresented: $showWidgetGallery) {
            // Screenshot / design-review aid only (`-leafyWidgetGallery`); never shown in normal use.
            WidgetGalleryView()
        }
        .leafyBanner()
        .preferredColorScheme(settings.theme.colorScheme)
        .dynamicTypeSize(settings.dynamicTypeSize(base: systemTypeSize))
    }
}

/// A toolbar mic button that opens Leafy from any screen.
struct TalkToLeafyToolbarItem: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                AppModel.shared.presentAssistant(listen: true)
            } label: {
                Image(systemName: "mic.fill")
                    .frame(minWidth: LeafySpacing.target, minHeight: LeafySpacing.target)
            }
            .accessibilityLabel("Talk to Leafy")
        }
    }
}
