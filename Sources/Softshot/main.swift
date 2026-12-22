import AppKit

if CommandLine.arguments.contains("--self-test") {
    Task { exit(await SelfTest.run() ? 0 : 1) }
    RunLoop.main.run()
} else {
    let app = NSApplication.shared
    let delegate = MainActor.assumeIsolated { AppDelegate() }
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
