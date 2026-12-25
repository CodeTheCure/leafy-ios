import SwiftUI

/// What every screen that can cover the app needs: the banner above it, and the ability to open
/// Leafy on top of it without closing it (a half-written form stays as it was).
extension View {
    /// Put this on the root of each sheet and full-screen cover.
    func leafySheetRoot() -> some View {
        modifier(LeafyAssistantHost()).leafyBanner()
    }

    /// The app-wide banner, drawn over this view.
    func leafyBanner() -> some View {
        modifier(LeafyBannerOverlay())
    }

    /// Presents the assistant from `host` while it is the screen on top (`nil` is the tab bar).
    func leafyAssistantSheet(host: UUID?) -> some View {
        sheet(isPresented: AppModel.shared.assistantBinding(for: host)) {
            AssistantSheet()
                .onAppear { AppModel.shared.assistantDidAppear() }
                .leafyBanner()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Color.lfBgRaised)
        }
    }
}

private struct LeafyAssistantHost: ViewModifier {
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .leafyAssistantSheet(host: id)
            .onAppear { AppModel.shared.addSheetHost(id) }
            .onDisappear { AppModel.shared.removeSheetHost(id) }
    }
}

private struct LeafyBannerOverlay: ViewModifier {
    func body(content: Content) -> some View {
        let model = AppModel.shared
        content
            .overlay(alignment: .top) {
                if let banner = model.banner {
                    BannerView(banner: banner) { model.banner = nil }
                        .transition(.opacity)
                        .padding(.top, LeafySpacing.s)
                }
            }
            .animation(LeafyMotion.reduced, value: model.banner)
    }
}
