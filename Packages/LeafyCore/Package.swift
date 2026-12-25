// swift-tools-version: 6.0
// LeafyCore — pure, platform-neutral logic shared by the Leafy app, its widgets and tests:
// synced record shapes (with unknown-field preservation), text search (BM25), speech metrics,
// medication schedules, and Leafy's pixel-art pose pack + mood animations.
import PackageDescription

let package = Package(
    name: "LeafyCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "LeafyCore", targets: ["LeafyCore"]),
    ],
    targets: [
        .target(
            name: "LeafyCore",
            resources: [.copy("Resources/leafy-poses.json")]
        ),
        .testTarget(
            name: "LeafyCoreTests",
            dependencies: ["LeafyCore"]
        ),
    ],
    swiftLanguageModes: [.v5]
)
