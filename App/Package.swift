// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MultiP-latform",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "MultiP-latform", path: "Sources/MultiP-latform")
    ]
)
