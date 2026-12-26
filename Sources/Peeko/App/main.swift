import AppKit

if CommandLine.arguments.contains("--self-test") {
    Task { exit(await SelfTest.run() ? 0 : 1) }
    RunLoop.main.run()
} else if let code = AgentRelay.run(CommandLine.arguments) {
    exit(code)
} else {
    let app = NSApplication.shared
    let delegate = MainActor.assumeIsolated { AppDelegate() }
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
