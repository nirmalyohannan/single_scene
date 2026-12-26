// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SingleSceneDesktop",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "Desktop"),
        .executableTarget(name: "SingleSceneDesktop", dependencies: ["Desktop"], path: "Sources/App"),
        .testTarget(name: "DesktopTests", dependencies: ["Desktop"]),
    ]
)
