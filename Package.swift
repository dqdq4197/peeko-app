// swift-tools-version:5.9
import PackageDescription

// 소개 영상 촬영과 손으로 돌리는 시험(Sources/Peeko/Tools)은 PEEKO_TOOLS=1로 빌드할 때만 넣는다. 배포하는 앱에는 들어가지 않는다.
let tools = Context.environment["PEEKO_TOOLS"] == "1"

let package = Package(
    name: "Peeko",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1")],
    targets: [.executableTarget(name: "Peeko", dependencies: [.product(name: "Sparkle", package: "Sparkle")], path: "Sources/Peeko", exclude: tools ? [] : ["Tools"], swiftSettings: tools ? [.define("TOOLS")] : [],
                                linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])])]
)
