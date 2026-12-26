@testable import PeekoCore

/// 앱의 main이 점검을 부르는 문.
public enum Checks {
    public static func pass() async -> Bool { await SelfTest.run() }
    #if TOOLS
    @MainActor public static func addTools() { AppDelegate.tools = { $0.runLiveTests($1, menu: $2) } }
    #endif
}

// SwiftUI에도 같은 이름이 있어 앱의 것을 가리킨다.
typealias PointerStyle = PeekoCore.PointerStyle
typealias WindowStyle = PeekoCore.WindowStyle
