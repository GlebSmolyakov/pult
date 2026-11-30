// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Pult",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "PultCore", targets: ["PultCore"]),
        .library(name: "ClipboardModule", targets: ["ClipboardModule"]),
        .executable(name: "Pult", targets: ["Pult"]),
        .executable(name: "PultChecks", targets: ["PultChecks"])
    ],
    targets: [
        .target(name: "PultCore"),
        .target(name: "ClipboardModule", dependencies: ["PultCore"], linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "Pult", dependencies: ["PultCore", "ClipboardModule"]),
        .executableTarget(name: "PultChecks", dependencies: ["ClipboardModule", "PultCore"])
    ],
    swiftLanguageModes: [.v5]
)
