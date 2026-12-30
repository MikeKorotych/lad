// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Lad",
    platforms: [.macOS(.v26)],
    dependencies: [
        // Finds, checks and installs new versions.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1"),
    ],
    targets: [
        // The rules: loudness, when the music steps back, whose sound it is, what the music page says. No interface here.
        .target(name: "LadCore", path: "Sources/LadCore"),
        .executableTarget(name: "Lad", dependencies: ["LadCore", .product(name: "Sparkle", package: "Sparkle")], path: "Sources/Lad"),
        .testTarget(name: "LadCoreTests", dependencies: ["LadCore"], path: "Tests/LadCoreTests"),
    ],
    swiftLanguageModes: [.v5]
)
