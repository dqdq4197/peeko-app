import Foundation
import PeekoChecks
import PeekoCore

if CommandLine.arguments.contains("--self-test") {
    Task { exit(await Checks.pass() ? 0 : 1) }
    RunLoop.main.run()
} else if let code = relayAgent(CommandLine.arguments) {
    exit(code)
} else {
    #if TOOLS
    MainActor.assumeIsolated { Checks.addTools() }
    #endif
    MainActor.assumeIsolated { launchPeeko() }
}
