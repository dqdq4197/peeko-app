import AppKit

/// 앱을 켠다. 끝날 때까지 돌아오지 않는다.
@MainActor public func launchPeeko() {
    let app = NSApplication.shared, delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
