// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Noodle",
    platforms: [.macOS("14.4")],
    targets: [
        .target(name: "NoodleCore"),
        .executableTarget(name: "Noodle", dependencies: ["NoodleCore"]),
        .executableTarget(name: "analyze", dependencies: ["NoodleCore"]),
        .testTarget(name: "NoodleCoreTests", dependencies: ["NoodleCore"]),
    ]
)
