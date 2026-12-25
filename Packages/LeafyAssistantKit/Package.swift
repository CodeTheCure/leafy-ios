// swift-tools-version: 6.0
// LeafyAssistantKit — the pure, testable half of the Leafy assistant: the local intent router and
// time grammar (ported from Rivertide router.ts / time-grammar.ts), emergency wording, tool schemas,
// and the Claude / OpenAI-compatible wire formats. Speech, models and UI live in the app.
import PackageDescription

let package = Package(
    name: "LeafyAssistantKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "LeafyAssistantKit", targets: ["LeafyAssistantKit"]),
    ],
    dependencies: [
        .package(path: "../LeafyCore"),
    ],
    targets: [
        .target(
            name: "LeafyAssistantKit",
            dependencies: ["LeafyCore"]
        ),
        .testTarget(
            name: "LeafyAssistantKitTests",
            dependencies: ["LeafyAssistantKit", "LeafyCore"]
        ),
    ],
    swiftLanguageModes: [.v5]
)
