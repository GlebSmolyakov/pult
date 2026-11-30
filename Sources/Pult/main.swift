import AppKit
import ScreenshotModule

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
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
