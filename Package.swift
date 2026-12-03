// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Pult",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "BrathArt", targets: ["BrathArt"]),
        .library(name: "PultCore", targets: ["PultCore"]),
        .library(name: "ClipboardModule", targets: ["ClipboardModule"]),
        .library(name: "ScreenshotModule", targets: ["ScreenshotModule"]),
        .executable(name: "Pult", targets: ["Pult"]),
        .executable(name: "PultChecks", targets: ["PultChecks"]),
        .executable(name: "PultUpdater", targets: ["PultUpdater"])
    ],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")],
    targets: [
        .target(name: "BrathArt", linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("Metal")]),
        .target(name: "PultCore"),
        .target(name: "PultUpdateProtocol"),
        .target(name: "PultUpdates", dependencies: ["PultCore", "PultUpdateProtocol"]),
        .executableTarget(name: "PultUpdater", dependencies: ["PultUpdateProtocol", .product(name: "Sparkle", package: "Sparkle")], linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .target(name: "ScreenshotModule", dependencies: ["PultCore"]),
        .target(name: "LayoutModule", dependencies: ["PultCore"]),
        .target(name: "ClipboardModule", dependencies: ["PultCore"], linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "PultSettingsUI", dependencies: ["PultCore", "ClipboardModule", "ScreenshotModule"], path: "Sources/Pult", exclude: ["AppDelegate.swift", "FrameRendering.swift", "main.swift"], sources: ["SettingsView.swift"]),
        .executableTarget(name: "Pult", dependencies: ["PultCore", "ClipboardModule", "ScreenshotModule", "LayoutModule", "PultSettingsUI", "PultUpdates"], exclude: ["SettingsView.swift"]),
        .executableTarget(name: "PultChecks", dependencies: ["ClipboardModule", "PultCore", "ScreenshotModule", "LayoutModule", "PultSettingsUI", "PultUpdates", "PultUpdateProtocol", "BrathArt"])
    ],
    swiftLanguageModes: [.v5]
)
