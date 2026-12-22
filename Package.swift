// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Softshot",
    platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "Softshot", path: "Sources/Softshot")]
)
