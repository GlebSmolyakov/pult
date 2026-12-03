import AppKit
import BrathApp

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let presence = BrathPresence(peekImmediately: CommandLine.arguments.contains("--peek-now"))
    application.setActivationPolicy(.accessory)
    application.delegate = presence
    HostWatch.shared.start()
    withExtendedLifetime(presence) { application.run() }
}
