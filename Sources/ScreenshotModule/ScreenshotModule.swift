import AppKit
import ScreenCaptureKit
import PultCore

@MainActor public final class ScreenshotModule {
    private let hotkeys: HotkeyCenter
    private let settings: PultSettings
    private let permission = ShotPermission()
    private var windows: [ShotWindow] = []
    private var activeEditor: ShotEditorView?
    private var previousApplication: NSRunningApplication?
    private var capturing = false
    private var recording = false
    private var registered = false
    private var settingsObserver: NSObjectProtocol?
    private var recordingObserver: NSObjectProtocol?
    private var resignObserver: NSObjectProtocol?
    private var activateObserver: NSObjectProtocol?
    private var workspaceObserver: NSObjectProtocol?
    private var captureID: UUID?
    private var saving = false
    private lazy var session: ShotSession = {
        let session = ShotSession(prepare: { [weak self] in
            guard let editor = self?.activeEditor else { throw ShotError.image }
            editor.commitText()
            return try ShotRenderer.png(ShotRenderer.result(editor.source, state: editor.state, size: editor.bounds.size, scale: editor.scale))
        }, copy: { data in
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            return pasteboard.writeObjects([ShotRenderer.pasteboardItem(png: data)])
        })
        session.onHide = { [weak self] in self?.windows.forEach { $0.orderOut(nil) } }
        session.onClose = { [weak self] restore in
            guard let self else { return }
            self.windows.forEach { $0.orderOut(nil); $0.close() }
            self.windows.removeAll(); self.activeEditor = nil
            let previous = self.previousApplication; self.previousApplication = nil
            if restore { previous?.activate(options: []) }
        }
        session.onFailure = { [weak self] message in self?.reportCopyFailure(message) }
        return session
    }()
    private var toast: NSPanel?
    private var toastDismiss: DispatchWorkItem?
    public var onStatusChange: (() -> Void)?
    public private(set) var captureFailure: String?
    public var status: String? {
        if recording { return "Снимки: запись сочетания" }
        if !registered { return "Хоткей \(settings.screenshotHotkey.displayString) занят — выключите системное сочетание снимка области" }
        if !CGPreflightScreenCaptureAccess() { return "Снимки: разрешите «Запись экрана» в настройках macOS" }
        return captureFailure
    }
    public init(settings: PultSettings = .shared, hotkeys: HotkeyCenter = .shared) { self.settings = settings; self.hotkeys = hotkeys }
    public func start() {
        refreshHotkey()
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.willResignActiveNotification, object: NSApp, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.captureID = nil
                self?.session.deactivate()
            }
        }
        activateObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: NSApp, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.resumeEditor()
            }
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
                if self.capturing, app.processIdentifier != self.previousApplication?.processIdentifier { self.captureID = nil }
                self.session.deactivate()
            }
        }
        settingsObserver = NotificationCenter.default.addObserver(forName: .pultSettingsDidChange, object: settings, queue: .main) { [weak self] note in
            guard note.userInfo?["key"] as? String == "screenshotHotkey" else { return }
            MainActor.assumeIsolated { self?.refreshHotkey() }
        }
        recordingObserver = NotificationCenter.default.addObserver(forName: .pultHotkeyRecordingChanged, object: nil, queue: .main) { [weak self] note in
            let value = note.userInfo?["recording"] as? Bool ?? false
            MainActor.assumeIsolated {
                guard let self else { return }
                self.recording = value
                if value { self.hotkeys.unregister(id: "screenshot.area"); self.registered = false; self.onStatusChange?() }
                else { self.refreshHotkey() }
            }
        }
    }
    public func stop() {
        hotkeys.unregister(id: "screenshot.area")
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
        if let recordingObserver { NotificationCenter.default.removeObserver(recordingObserver) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        if let activateObserver { NotificationCenter.default.removeObserver(activateObserver) }
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        resignObserver = nil; activateObserver = nil; workspaceObserver = nil; captureID = nil
        session.discard()
        settingsObserver = nil; recordingObserver = nil
        windows.forEach { $0.orderOut(nil); $0.close() }; windows.removeAll(); activeEditor = nil
        toastDismiss?.cancel(); toast?.orderOut(nil); toast = nil
    }
    public func retryHotkey() { if !registered { refreshHotkey() } }
    public func refreshHotkey() {
        guard !recording else { return }
        registered = hotkeys.register(id: "screenshot.area", combo: settings.screenshotHotkey) { [weak self] in self?.captureArea() }
        onStatusChange?()
    }
    public func captureArea() {
        guard !recording else { return }
        if session.isSuspended {
            NSApp.activate(ignoringOtherApps: true)
            resumeEditor()
            return
        }
        guard !capturing, windows.isEmpty, !recording else { return }
        previousApplication = NSWorkspace.shared.frontmostApplication
        guard permission.check(preflight: { CGPreflightScreenCaptureAccess() }, request: { _ = CGRequestScreenCaptureAccess() }) else {
            explainPermission(); onStatusChange?(); return
        }
        toastDismiss?.cancel(); toast?.orderOut(nil); toast = nil
        capturing = true; captureFailure = nil
        let captureID = UUID(); self.captureID = captureID
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.capturing = false; self.captureID = nil; self.onStatusChange?() }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let excluded = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
                var captures: [(NSScreen, CGImage)] = []
                for screen in NSScreen.screens {
                    guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                          let display = content.displays.first(where: { $0.displayID == number.uint32Value }) else { throw ShotError.display }
                    let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
                    let config = SCStreamConfiguration()
                    config.width = Int((screen.frame.width * screen.backingScaleFactor).rounded())
                    config.height = Int((screen.frame.height * screen.backingScaleFactor).rounded())
                    config.showsCursor = false
                    config.captureResolution = .best
                    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    captures.append((screen, image))
                }
                guard !captures.isEmpty else { throw ShotError.display }
                guard self.captureID == captureID else { return }
                self.show(captures)
            } catch {
                self.captureFailure = "Снимки: не удалось захватить экран — проверьте разрешение «Запись экрана»"
                self.showMessage(self.captureFailure ?? "Не удалось сделать снимок")
            }
        }
    }
    private func explainPermission() {
        let alert = NSAlert()
        alert.messageText = "Разрешите Пульту запись экрана"
        alert.informativeText = "Это нужно, чтобы заморозить экраны и выделить область снимка. В разделе «Запись экрана» включите Пульт, затем повторите снимок. Если macOS попросит, перезапустите Пульт. Содержимое снимков остаётся на этом Mac."
        alert.addButton(withTitle: "Открыть настройки")
        alert.addButton(withTitle: "Позже")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
    }
    private func show(_ captures: [(NSScreen, CGImage)]) {
        activeEditor = nil
        session.begin()
        for (screen, image) in captures {
            let window = ShotWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = NSWindow.Level(rawValue: max(NSWindow.Level.screenSaver.rawValue, Int(CGShieldingWindowLevel())) + 1)
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.backgroundColor = .clear; window.isOpaque = true; window.hasShadow = false
            window.acceptsMouseMovedEvents = true
            let view = ShotEditorView(image: image, size: screen.frame.size, scale: CGFloat(image.width) / screen.frame.width)
            view.onSelected = { [weak self, weak view] in
                guard let self, let view else { return }
                self.activeEditor = view
                self.session.selected()
                for w in self.windows { (w.contentView as? ShotEditorView)?.otherScreenEditing = w.contentView !== view }
            }
            view.onFinish = { [weak self] save in self?.finish(save: save) }
            window.contentView = view
            windows.append(window)
        }
        NSApp.activate(ignoringOtherApps: true)
        windows.forEach { $0.orderFrontRegardless() }
        let mouse = NSEvent.mouseLocation
        let focused = windows.first { $0.frame.contains(mouse) } ?? windows.first
        focused?.makeKeyAndOrderFront(nil)
        focused?.makeFirstResponder(focused?.contentView)
    }
    private func finish(save: Bool) {
        guard !saving else { return }
        activeEditor?.errorMessage = nil
        guard let attempt = session.finish(), save else { return }
        guard let data = attempt.data else {
            reportCopyFailure(attempt.message(file: .failure(ShotError.image)) ?? ShotExportAttempt.copyError)
            return
        }
        saving = true
        let editor = activeEditor
        Task { @MainActor [weak self, weak editor] in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<URL, Error> in
                Result { try ShotFiles.save(data) }
            }.value
            guard let self else { return }
            self.saving = false
            let message = attempt.message(file: result) ?? ShotExportAttempt.copyError
            if !attempt.copied, self.activeEditor === editor { self.reportCopyFailure(message) }
            else { self.showMessage(message) }
        }
    }
    private func reportCopyFailure(_ message: String) {
        activeEditor?.errorMessage = message
        if session.isSuspended { showMessage(message + "\nПовторите \(settings.screenshotHotkey.displayString), чтобы вернуться к редактору.") }
    }
    private func resumeEditor() {
        guard NSApp.isActive, session.resume() else { return }
        toastDismiss?.cancel(); toast?.orderOut(nil); toast = nil
        windows.forEach { $0.orderFrontRegardless() }
        activeEditor?.window?.makeKeyAndOrderFront(nil)
    }
    private func showMessage(_ message: String) {
        toastDismiss?.cancel(); toast?.orderOut(nil)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1000, height: 700)
        let panel = NSPanel(contentRect: CGRect(x: area.midX - 280, y: area.minY + 70, width: 560, height: 100), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; panel.hasShadow = true
        let label = NSTextField(wrappingLabelWithString: message)
        label.frame = CGRect(x: 18, y: 12, width: 524, height: 76); label.font = .systemFont(ofSize: 14, weight: .medium)
        panel.contentView?.addSubview(label); panel.orderFrontRegardless(); toast = panel
        let dismiss = DispatchWorkItem { [weak self, weak panel] in
            panel?.orderOut(nil)
            if self?.toast === panel { self?.toast = nil }
        }
        toastDismiss = dismiss
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: dismiss)
    }
}
