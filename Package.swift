// swift-tools-version:5.9
import PackageDescription

// 앱(PeekoCore)과 점검(PeekoChecks)을 나눠 만들고, 받는 앱 하나에 함께 넣는다. 사용자가 받을 바로 그 파일을 점검하기 위해서다.
// 점검은 빠르게 돌 필요가 없으므로 최적화하지 않는다. 함께 최적화하면 빌드 시간의 절반이 점검에 든다.
// 소개 영상 촬영과 손으로 돌리는 시험(Sources/Peeko/Tools)은 PEEKO_TOOLS=1로 빌드할 때만 넣는다. 배포하는 앱에는 들어가지 않는다.
let tools = Context.environment["PEEKO_TOOLS"] == "1"
let flags: [SwiftSetting] = tools ? [.define("TOOLS")] : []

// 단축어 앱에 보일 동작의 이름과 값을 컴파일러가 적어 두게 한다. build.sh가 적을 곳을 정하고 Release/intents.sh가 읽는다.
// 칩 두 개를 한 번에 빌드하면 Xcode의 빌드 방식이 스스로 적으므로 넣지 않는다. 함께 넣으면 부딪쳐 빌드가 실패한다.
let intents = Context.environment["PEEKO_INTENTS"].map { ["-emit-const-values-path", $0, "-Xfrontend", "-const-gather-protocols-file", "-Xfrontend", Context.packageDirectory + "/Release/intents.json"] } ?? []

// 화면에 보이는 문구를 컴파일러가 적어 두게 한다. build.sh가 적을 곳을 정하고 Release/words.py가 읽는다.
let words = Context.environment["PEEKO_WORDS"].map { ["-emit-localized-strings", "-emit-localized-strings-path", $0] } ?? []

let package = Package(
    name: "Peeko",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1")],
    targets: [
        // -enable-testing은 점검이 앱의 안쪽을 볼 수 있게 한다.
        .target(name: "PeekoCore", dependencies: [.product(name: "Sparkle", package: "Sparkle")], path: "Sources/Peeko", exclude: ["Tests", "Tools"], swiftSettings: flags + [.unsafeFlags(["-enable-testing"] + intents + words)]),
        .target(name: "PeekoChecks", dependencies: ["PeekoCore"], path: "Sources/Peeko", sources: tools ? ["Tests", "Tools"] : ["Tests"], swiftSettings: flags + [.unsafeFlags(["-Onone"])]),
        .executableTarget(name: "Peeko", dependencies: ["PeekoCore", "PeekoChecks"], path: "Sources/Main", swiftSettings: flags,
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
    ]
)
