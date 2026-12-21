// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MultiProid",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "MultiProid", path: "Sources/MultiProid")
    ]
)
