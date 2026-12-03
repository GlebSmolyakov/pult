// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Pult",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "BrathArt", targets: ["BrathArt"]),
        .library(name: "PultCore", targets: ["PultCore"]),
        .library(name: "BrathProtocol", targets: ["BrathProtocol"]),
        .library(name: "BrathCore", targets: ["BrathCore"]),
        .library(name: "ClipboardModule", targets: ["ClipboardModule"]),
        .library(name: "ScreenshotModule", targets: ["ScreenshotModule"]),
        .executable(name: "Pult", targets: ["Pult"]),
        .executable(name: "Brath", targets: ["Brath"]),
        .executable(name: "PultChecks", targets: ["PultChecks"]),
        .executable(name: "PultUpdater", targets: ["PultUpdater"])
    ],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")],
    targets: [
        .target(name: "BrathArt", linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("Metal")]),
        .target(name: "PultCore"),
        .target(name: "BrathProtocol"),
        .target(name: "BrathCore", dependencies: ["BrathProtocol"]),
        .target(name: "BrathApp", dependencies: ["BrathCore", "BrathArt", "BrathProtocol"], path: "Sources/Brath", exclude: ["main.swift"]),
        .executableTarget(name: "Brath", dependencies: ["BrathApp"], path: "Sources/Brath", exclude: ["BrathDirector.swift", "NotchWindow.swift", "BrathPresence.swift", "BrathCard.swift", "StatusFallback.swift", "HostWatch.swift"], sources: ["main.swift"]),
        .target(name: "PultUpdateProtocol"),
        .target(name: "PultUpdates", dependencies: ["PultCore", "PultUpdateProtocol"]),
        .executableTarget(name: "PultUpdater", dependencies: ["PultUpdateProtocol", .product(name: "Sparkle", package: "Sparkle")], linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .target(name: "ScreenshotModule", dependencies: ["PultCore", "BrathProtocol"]),
        .target(name: "LayoutModule", dependencies: ["PultCore", "BrathProtocol"]),
        .target(name: "ClipboardModule", dependencies: ["PultCore", "BrathProtocol"], linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "PultSettingsUI", dependencies: ["PultCore", "ClipboardModule", "ScreenshotModule", "BrathProtocol"], path: "Sources/Pult", exclude: ["AppDelegate.swift", "FrameRendering.swift", "main.swift"], sources: ["SettingsView.swift", "BrathLauncher.swift"]),
        .executableTarget(name: "Pult", dependencies: ["PultCore", "ClipboardModule", "ScreenshotModule", "LayoutModule", "PultSettingsUI", "PultUpdates", "BrathProtocol"], exclude: ["SettingsView.swift", "BrathLauncher.swift"]),
        .executableTarget(name: "PultChecks", dependencies: ["ClipboardModule", "PultCore", "ScreenshotModule", "LayoutModule", "PultSettingsUI", "PultUpdates", "PultUpdateProtocol", "BrathProtocol", "BrathCore", "BrathArt", "BrathApp"])
    ],
    swiftLanguageModes: [.v5]
)
