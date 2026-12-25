// swift-tools-version: 6.0
// LeafySync — the pure, testable half of Leafy's end-to-end encrypted sync (docs/SYNC.md):
// AES-256-GCM record sealing, HKDF key wrapping, Crockford base32 recovery keys and the
// last-writer-wins merge rules. The Supabase I/O lives in the app (Leafy/Sync).
import PackageDescription

let package = Package(
    name: "LeafySync",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "LeafySync", targets: ["LeafySync"]),
    ],
    dependencies: [
        .package(path: "../LeafyCore"),
    ],
    targets: [
        .target(
            name: "LeafySync",
            dependencies: ["LeafyCore"]
        ),
        .testTarget(
            name: "LeafySyncTests",
            dependencies: ["LeafySync", "LeafyCore"],
            resources: [.copy("Resources/sync-test-vectors.json")]
        ),
    ],
    swiftLanguageModes: [.v5]
)
