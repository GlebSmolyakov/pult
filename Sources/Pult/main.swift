import AppKit
import ScreenshotModule
import PultCore

let app = NSApplication.shared
if CommandLine.arguments.dropFirst().contains("--render-screenshot-frames") {
    do {
        try MainActor.assumeIsolated { try ScreenshotFrames.run(arguments: Array(CommandLine.arguments.dropFirst())) }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("Screenshot frame rendering failed: \(error)\n".utf8))
        exit(1)
    }
}
if CommandLine.arguments.dropFirst().contains("--render-frames") {
    do {
        try MainActor.assumeIsolated { try FrameRendering.run(arguments: Array(CommandLine.arguments.dropFirst())) }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("Frame rendering failed: \(error)\n".utf8))
        exit(1)
    }
}
if CommandLine.arguments.contains("--login-maintenance") {
    var finished = false
    var succeeded = false
    MainActor.assumeIsolated {
        LoginLaunchController.shared.performPendingChange { result in
            succeeded = result
            finished = true
        }
    }
    let deadline = Date().addingTimeInterval(20)
    while !finished && Date() < deadline { _ = RunLoop.main.run(mode: .default, before: deadline) }
    exit(succeeded ? 0 : 1)
}
let lease: SingleInstanceLease?
do {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    lease = try SingleInstanceLease.acquire(at: support.appendingPathComponent("Pult/process.lock"))
} catch {
    exit(AppExitPolicy.normal)
}
if let code = AppExitPolicy.duplicate(acquired: lease != nil, activate: {
    NSRunningApplication.runningApplications(withBundleIdentifier: "local.pult")
        .first { $0.processIdentifier != getpid() && !$0.isTerminated }?
        .activate(options: [])
}) { exit(code) }
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

withExtendedLifetime(lease) { exit(AppExitPolicy.normal) }
