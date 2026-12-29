// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Toolbox",
    platforms: [.macOS(.v14)],
    products: [
        // Shared by the app and the Finder extension. Foundation only.
        .library(name: "FinderMenuCore", targets: ["FinderMenuCore"]),
        // What every tool builds on.
        .library(name: "ToolKit", targets: ["ToolKit"]),
        // The tools themselves, one folder each.
        .library(name: "Tools", targets: ["Tools"]),
    ],
    targets: [
        .target(name: "FinderMenuCore"),
        .target(name: "ToolKit"),
        .target(name: "Tools", dependencies: ["ToolKit", "FinderMenuCore"]),
        .testTarget(name: "ToolsTests", dependencies: ["Tools", "ToolKit", "FinderMenuCore"]),
    ],
    swiftLanguageModes: [.v5]
)
