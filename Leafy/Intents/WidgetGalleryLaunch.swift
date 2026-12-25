import Foundation

/// Launch argument that opens the in-app widget gallery (screenshots and design review only).
enum WidgetGalleryLaunch {
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("-leafyWidgetGallery") }
}
