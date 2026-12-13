// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MTPLite",
    platforms: [.macOS(.v13)],
    targets: [
        // Exposes libmtp (installed via `brew install libmtp`) as a C module for Swift.
        .systemLibrary(name: "CLibMTP", pkgConfig: nil),

        // Thin Swift layer over the libmtp C API: opening the device, listing storage/files, download/upload.
        .target(
            name: "MTPCore",
            dependencies: ["CLibMTP"],
            linkerSettings: [
                .unsafeFlags(["-L/opt/homebrew/lib", "-lmtp"])
            ]
        ),

        // SwiftUI app (single window, file list + transfer progress).
        .executableTarget(
            name: "MTPLiteApp",
            dependencies: ["MTPCore"]
        ),

        .testTarget(name: "MTPCoreTests", dependencies: ["MTPCore"])
    ]
)
