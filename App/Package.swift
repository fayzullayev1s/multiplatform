// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MultiPlatform",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "MultiPlatform", path: "Sources/MultiPlatform")
    ]
)
