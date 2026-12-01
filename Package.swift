// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Pult",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "PultCore", targets: ["PultCore"]),
        .library(name: "ClipboardModule", targets: ["ClipboardModule"]),
        .library(name: "ScreenshotModule", targets: ["ScreenshotModule"]),
        .executable(name: "Pult", targets: ["Pult"]),
        .executable(name: "PultChecks", targets: ["PultChecks"])
    ],
    targets: [
        .target(name: "PultCore"),
        .target(name: "ScreenshotModule", dependencies: ["PultCore"]),
        .target(name: "LayoutModule", dependencies: ["PultCore"]),
        .target(name: "ClipboardModule", dependencies: ["PultCore"], linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "PultSettingsUI", dependencies: ["PultCore", "ClipboardModule", "ScreenshotModule"], path: "Sources/Pult", exclude: ["AppDelegate.swift", "FrameRendering.swift", "main.swift"], sources: ["SettingsView.swift"]),
        .executableTarget(name: "Pult", dependencies: ["PultCore", "ClipboardModule", "ScreenshotModule", "LayoutModule", "PultSettingsUI"], exclude: ["SettingsView.swift"]),
        .executableTarget(name: "PultChecks", dependencies: ["ClipboardModule", "PultCore", "ScreenshotModule", "LayoutModule", "PultSettingsUI"])
    ],
    swiftLanguageModes: [.v5]
)
