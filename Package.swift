// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Halo",
    platforms: [.macOS(.v26)],
    targets: [
        // Pure logic: script parsing, voice-follow alignment, talking-points matching. No AppKit.
        .target(name: "HaloCore", path: "Sources/HaloCore",
                swiftSettings: [.swiftLanguageMode(.v5)]),
        // The macOS app.
        // UI type is Apple's system faces (SF Pro, New York) via system APIs, so no fonts are bundled.
        .executableTarget(name: "Halo", dependencies: ["HaloCore"], path: "Sources/Halo",
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        // Test runner (XCTest/Testing aren't available with Command Line Tools only).
        .executableTarget(name: "HaloChecks", dependencies: ["HaloCore"], path: "Sources/HaloChecks",
                          swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
