// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ClipTray",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "ClipTray", path: "Sources/ClipTray")
    ]
)
