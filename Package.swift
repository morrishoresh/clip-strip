// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ClipStrip",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "ClipStrip", path: "Sources/ClipStrip")
    ]
)
