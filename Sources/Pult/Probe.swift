import AppKit
import ApplicationServices
import Carbon.HIToolbox
import os

let realHome: String = {
    if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir { return String(cString: dir) }
    return NSHomeDirectory()
}()
let probeDir = URL(fileURLWithPath: realHome).appendingPathComponent("Projects/pult/probe", isDirectory: true)
let reportURL = probeDir.appendingPathComponent("report.log")
let stamp = ISO8601DateFormatter()
let logger = Logger(subsystem: "local.pult", category: "probe")

func report(_ text: String) {
    logger.notice("PULT \(text, privacy: .public)")
    let line = "\(stamp.string(from: Date())) \(text)\n"
    guard let data = line.data(using: .utf8) else { return }
    if let handle = try? FileHandle(forWritingTo: reportURL) {
        handle.seekToEndOfFile()
        handle.write(data)
        try? handle.close()
    } else {
        try? data.write(to: reportURL)
    }
}

var keyDownCount = 0
var flagsCount = 0
var ownPostedSeen = 0
var listenTap: CFMachPort?
let ownMarker: Int64 = 0x50554C54

let tapCallback: CGEventTapCallBack = { _, type, event, _ in
    switch type {
    case .keyDown:
        keyDownCount += 1
    case .flagsChanged:
        flagsCount += 1
        if event.getIntegerValueField(.eventSourceUserData) == ownMarker { ownPostedSeen += 1 }
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        report("KB tap disabled by system type=\(type.rawValue)")
        if let tap = listenTap { CGEvent.tapEnable(tap: tap, enable: true) }
    default:
        break
    }
    return Unmanaged.passUnretained(event)
}

let passthroughCallback: CGEventTapCallBack = { _, _, event, _ in
    Unmanaged.passUnretained(event)
}

func passivePhase(done: @escaping () -> Void) {
    let sandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    report("ENV sandboxed=\(sandboxed) os=\(ProcessInfo.processInfo.operatingSystemVersionString)")
    listenSocketCheck()
    directConnectCheck()
    pasteboardCheck()
    networkCheck(done: done)
}

func listenSocketCheck() {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { report("NET socket failed errno=\(errno)"); return }
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = 0
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    let bound = withUnsafePointer(to: &addr) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    let bindErrno = errno
    let listened = bound == 0 ? listen(fd, 1) : -1
    let listenErrno = errno
    report("NET listen bind=\(bound) bindErrno=\(bindErrno) listen=\(listened) listenErrno=\(listenErrno)")
    close(fd)
}

func directConnectCheck() {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { report("NET direct socket failed errno=\(errno)"); return }
    var timeout = timeval(tv_sec: 5, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = in_port_t(443).bigEndian
    addr.sin_addr.s_addr = inet_addr("17.253.144.10")
    let connected = withUnsafePointer(to: &addr) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    report("NET direct connect=\(connected) errno=\(errno)")
    close(fd)
}

func networkCheck(done: @escaping () -> Void) {
    var request = URLRequest(url: URL(string: "https://www.apple.com/library/test/success.html")!)
    request.timeoutInterval = 10
    URLSession.shared.dataTask(with: request) { _, response, error in
        if let error = error as NSError? {
            report("NET outbound blocked domain=\(error.domain) code=\(error.code) \(error.localizedDescription)")
        } else {
            report("NET outbound OPEN status=\((response as? HTTPURLResponse)?.statusCode ?? -1)")
        }
        DispatchQueue.main.async(execute: done)
    }.resume()
}

@available(macOS 15.4, *)
func describe(_ behavior: NSPasteboard.AccessBehavior) -> String {
    switch behavior {
    case .default: return "default"
    case .ask: return "ask"
    case .alwaysAllow: return "alwaysAllow"
    case .alwaysDeny: return "alwaysDeny"
    @unknown default: return "unknown(\(behavior.rawValue))"
    }
}

func pasteboardCheck() {
    let pasteboard = NSPasteboard.general
    report("PB changeCount=\(pasteboard.changeCount)")
    if #available(macOS 15.4, *) {
        report("PB accessBehavior=\(describe(pasteboard.accessBehavior))")
    }
    report("PB types=\(pasteboard.types?.count ?? -1)")
    let text = pasteboard.string(forType: .string)
    report("PB stringRead=\(text != nil) length=\(text?.count ?? -1)")
    if #available(macOS 15.4, *) {
        report("PB accessBehaviorAfter=\(describe(pasteboard.accessBehavior))")
    }
}

func keyboardPhase(done: @escaping () -> Void) {
    let listenAccess = CGPreflightListenEventAccess()
    let postAccess = CGPreflightPostEventAccess()
    report("KB preflight listen=\(listenAccess) post=\(postAccess) axTrusted=\(AXIsProcessTrusted())")
    if !listenAccess { report("KB requestListen=\(CGRequestListenEventAccess())") }
    if !postAccess { report("KB requestPost=\(CGRequestPostEventAccess())") }
    let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.flagsChanged.rawValue)
    listenTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                  eventsOfInterest: mask, callback: tapCallback, userInfo: nil)
    report("KB listenTap created=\(listenTap != nil)")
    if let tap = listenTap {
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }
    let active = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                   eventsOfInterest: CGEventMask(1 << CGEventType.flagsChanged.rawValue),
                                   callback: passthroughCallback, userInfo: nil)
    report("KB activeTap created=\(active != nil)")
    if let active { CFMachPortInvalidate(active) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        let flagsBefore = flagsCount
        postMarkedShift()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            report("KB ownPostedSeen=\(ownPostedSeen) flagsDelta=\(flagsCount - flagsBefore) keyDown=\(keyDownCount)")
            layoutSwitchCheck {
                DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
                    report("KB after15s keyDown=\(keyDownCount) flags=\(flagsCount)")
                    done()
                }
            }
        }
    }
}

func postMarkedShift() {
    let source = CGEventSource(stateID: .hidSystemState)
    guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Shift), keyDown: true),
          let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Shift), keyDown: false) else {
        report("KB post cannot create events")
        return
    }
    down.flags = .maskShift
    up.flags = []
    down.setIntegerValueField(.eventSourceUserData, value: ownMarker)
    up.setIntegerValueField(.eventSourceUserData, value: ownMarker)
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
    report("KB posted marked shift")
}

func sourceID(_ source: TISInputSource) -> String {
    guard let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return "?" }
    return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
}

func layoutSwitchCheck(then next: @escaping () -> Void) {
    let filter: [String: Any] = [
        kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String,
        kTISPropertyInputSourceIsSelectCapable as String: true
    ]
    let list = (TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource]) ?? []
    let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
    let currentID = sourceID(current)
    report("KB layouts=\(list.map(sourceID)) current=\(currentID)")
    guard let target = list.first(where: { sourceID($0) != currentID }) else {
        report("KB layout switch: no other layout")
        next()
        return
    }
    let status = TISSelectInputSource(target)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        let now = sourceID(TISCopyCurrentKeyboardInputSource().takeRetainedValue())
        report("KB layout select status=\(status) now=\(now) expected=\(sourceID(target))")
        report("KB layout restore status=\(TISSelectInputSource(current))")
        next()
    }
}

func layoutPhase(done: @escaping () -> Void) {
    let filter: [String: Any] = [
        kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String,
        kTISPropertyInputSourceIsSelectCapable as String: true
    ]
    let list = (TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource]) ?? []
    let original = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
    let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"
    report("LAYOUT start current=\(sourceID(original)) frontmost=\(frontmost)")
    var remaining = 8
    func step() {
        guard remaining > 0 else {
            TISSelectInputSource(original)
            report("LAYOUT restored to \(sourceID(original))")
            done()
            return
        }
        remaining -= 1
        let currentID = sourceID(TISCopyCurrentKeyboardInputSource().takeRetainedValue())
        guard let target = list.first(where: { sourceID($0) != currentID }) else { done(); return }
        let status = TISSelectInputSource(target)
        let immediate = sourceID(TISCopyCurrentKeyboardInputSource().takeRetainedValue())
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            let at300 = sourceID(TISCopyCurrentKeyboardInputSource().takeRetainedValue())
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                let at1500 = sourceID(TISCopyCurrentKeyboardInputSource().takeRetainedValue())
                report("LAYOUT \(currentID) -> \(sourceID(target)) status=\(status) immediate=\(immediate == sourceID(target)) at300=\(at300 == sourceID(target)) at1500=\(at1500 == sourceID(target))")
                step()
            }
        }
    }
    step()
}

func screenPhase(interactive: Bool, done: @escaping () -> Void) {
    report("SCR preflight=\(CGPreflightScreenCaptureAccess())")
    let output = probeDir.appendingPathComponent(interactive ? "shot-interactive.png" : "shot.png")
    try? FileManager.default.removeItem(at: output)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    process.arguments = interactive ? ["-i", "-x", output.path] : ["-x", "-R0,0,900,560", output.path]
    process.terminationHandler = { finished in
        let attributes = try? FileManager.default.attributesOfItem(atPath: output.path)
        let size = (attributes?[.size] as? Int) ?? -1
        report("SCR exit=\(finished.terminationStatus) size=\(size) preflightAfter=\(CGPreflightScreenCaptureAccess())")
        DispatchQueue.main.async(execute: done)
    }
    do {
        try process.run()
    } catch {
        report("SCR run failed: \(error.localizedDescription)")
        done()
    }
}

func phaseArgument() -> String? {
    let args = CommandLine.arguments
    guard let index = args.firstIndex(of: "--phase"), index + 1 < args.count else { return nil }
    return args[index + 1]
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? FileManager.default.createDirectory(at: probeDir, withIntermediateDirectories: true)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "Пульт"
        let menu = NSMenu()
        menu.addItem(makeItem("Проверка: сеть и буфер", #selector(runPassive)))
        menu.addItem(makeItem("Проверка: клавиатура", #selector(runKeyboard)))
        menu.addItem(makeItem("Проверка: снимок области", #selector(runScreenInteractive)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Выход", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
        report("START build=2 pid=\(getpid()) args=\(CommandLine.arguments.dropFirst().joined(separator: " "))")
        let finish = { report("DONE"); NSApp.terminate(nil) }
        switch phaseArgument() {
        case "passive": passivePhase(done: finish)
        case "keyboard": keyboardPhase(done: finish)
        case "layout": layoutPhase(done: finish)
        case "screen": screenPhase(interactive: false, done: finish)
        case "screen-interactive": screenPhase(interactive: true, done: finish)
        default: report("IDLE")
        }
    }

    func makeItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: "")
        menuItem.target = self
        return menuItem
    }

    @objc func runPassive() { passivePhase {} }
    @objc func runKeyboard() { keyboardPhase {} }
    @objc func runScreenInteractive() { screenPhase(interactive: true) {} }
}
