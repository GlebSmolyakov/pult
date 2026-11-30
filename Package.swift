// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Pult",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Pult", path: "Sources/Pult")
    ],
    swiftLanguageModes: [.v5]
)
