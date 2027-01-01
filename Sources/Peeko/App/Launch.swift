import AppKit

/// 앱을 켠다. 끝날 때까지 돌아오지 않는다.
@MainActor public func launchPeeko() {
    let app = NSApplication.shared, delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}

/// 에이전트가 켠 것이면(`Peeko mcp`, `Peeko agent`) 그 일만 하고 끝낼 값을 돌려준다. 앱을 켤 것이면 nil.
public func relayAgent(_ args: [String]) -> Int32? { PermitWatch.answer(args) ?? AgentRelay.run(args) }
