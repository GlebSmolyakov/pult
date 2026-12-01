import AppKit
import ApplicationServices
import Carbon.HIToolbox
import PultCore

public final class LayoutModule {
    public static let eventTag: Int64 = 0x50554C544C4159
    public var onStatusChange: (() -> Void)?
    private let hotkeys: HotkeyCenter
    private let settings: PultSettings
    private let lock = NSRecursiveLock()
    private var table: LayoutTable?
    private var tap: CFMachPort?
    private var tapLoop: CFRunLoop?
    private var thread: Thread?
    private var retry: Timer?
    private var observers: [NSObjectProtocol] = []
    private var workspaceObserver: NSObjectProtocol?
    private var sourceObserver: NSObjectProtocol?
    private var state = LayoutTypingState()
    private var option = OptionGesture()
    private var eventQueue = LayoutEventQueue<CGEvent>()
    private var target: LayoutEventTarget { LayoutEventTarget(pid: LayoutFrontmost.shared.pid, generation: generation) }
    private var pending: Bool { eventQueue.isPending }
    private var operation: Int { eventQueue.operation }
    private var generation = 0
    private var currentLanguage: LayoutLanguage?
    private var expectedSource: LayoutLanguage?
    private var currentPID: pid_t?
    private var auto = true
    private var excludedIDs = Set<String>()
    private var recording = false
    private var dictionaries: [LayoutLanguage: String] = [:]
    private var failure: String?
    private var hotkeyOK = false
    private var selection: LayoutSelection?
    private lazy var selectionPasteboard = SystemLayoutPasteboard()
    private var selectionGate = LayoutSelectionGate()
    private var selectionPending: Bool { selectionGate.pending }
    private var dictionaryCache = LayoutDictionaryCache()
    private struct PendingCorrection {
        let id = UUID()
        let candidate: LayoutCandidate
        let token: Int
        let pid: pid_t?
        var applying = false
        var plan: LayoutCorrection
    }
    private var correction: PendingCorrection?
    private var busy: Bool { pending || selectionPending || correction != nil }
    private var stopped = false
    public init(settings: PultSettings = .shared, hotkeys: HotkeyCenter = .shared) { self.settings = settings; self.hotkeys = hotkeys }
    public var status: String? {
        lock.lock(); defer { lock.unlock() }
        if let failure { return failure }
        if !hotkeyOK { return "Раскладка: сочетание регистра занято" }
        for language in LayoutLanguage.allCases where dictionaries[language] == nil { return "Нет словаря \(language.dictionary)" }
        return nil
    }
    public func start() {
        do { table = try LayoutTable() } catch { failure = error.localizedDescription; return }
        _ = LayoutTable.current()
        LayoutFrontmost.shared.update()
        let available = NSSpellChecker.shared.availableLanguages
        for language in LayoutLanguage.allCases {
            dictionaries[language] = available.first { $0 == language.dictionary } ?? available.first { $0.hasPrefix(language.dictionary + "_") || $0.hasPrefix(language.dictionary + "-") }
        }
        refresh()
        refreshHotkey()
        observers.append(NotificationCenter.default.addObserver(forName: .pultSettingsDidChange, object: settings, queue: .main) { [weak self] notification in
            self?.refresh()
            if notification.userInfo?["key"] as? String == "layoutCaseHotkey" { self?.refreshHotkey() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .pultHotkeyRecordingChanged, object: nil, queue: .main) { [weak self] notification in
            guard let self else { return }
            self.lock.lock()
            self.recording = notification.userInfo?["recording"] as? Bool ?? false
            self.invalidate()
            self.lock.unlock()
            if self.recording { self.hotkeys.unregister(id: "layout.case") } else { self.refreshHotkey() }
        })
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in LayoutFrontmost.shared.update(); self?.refresh() }
        sourceObserver = DistributedNotificationCenter.default().addObserver(forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.lock.lock(); defer { self.lock.unlock() }
            let language = LayoutTable.current()
            if self.expectedSource != nil && language == self.expectedSource { self.expectedSource = nil }
            else if language != self.currentLanguage { self.invalidate(); self.currentLanguage = language }
        }
        createTap()
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.createTap() }
        retry = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    public func stop() {
        lock.lock(); stopped = true; cancelPending(replay: false)
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let tapLoop { CFRunLoopStop(tapLoop) }
        lock.unlock()
        retry?.invalidate()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        if let sourceObserver { DistributedNotificationCenter.default().removeObserver(sourceObserver) }
        hotkeys.unregister(id: "layout.case")
    }
    private func refresh() {
        lock.lock(); defer { lock.unlock() }
        auto = settings.layoutAutoSwitch
        excludedIDs = Set(settings.layoutExcludedBundleIDs)
        invalidate()
    }
    public func retryHotkey() { if !hotkeyOK && !recording { refreshHotkey() } }
    public func refreshHotkey() {
        guard !recording else { return }
        hotkeyOK = hotkeys.register(id: "layout.case", combo: settings.layoutCaseHotkey) { [weak self] in
            guard let self else { return }
            self.lock.lock(); defer { self.lock.unlock() }
            guard !self.busy, !self.recording, !IsSecureEventInputEnabled(), LayoutTable.current() != nil else { return }
            self.invalidate()
            self.beginSelection(changeCase: true)
        }
        onStatusChange?()
    }
    private func invalidate() { cancelPending(replay: false) }
    private func createTap() {
        lock.lock(); defer { lock.unlock() }
        guard !stopped else { return }
        if let tap {
            if !AXIsProcessTrusted() || !CGPreflightListenEventAccess() || !CGEvent.tapIsEnabled(tap: tap) { recoverTap(tap) }
            return
        }
        guard thread == nil else { return }
        guard AXIsProcessTrusted(), CGPreflightListenEventAccess() else {
            failure = "Раскладка: нужны Универсальный доступ и Мониторинг ввода"; onStatusChange?(); return
        }
        let thread = Thread { [weak self] in
            guard let self else { return }
            let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged] + LayoutMouseGesture.types
            let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
            let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                return Unmanaged<LayoutModule>.fromOpaque(context).takeUnretainedValue().receive(type, event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
            self.lock.lock()
            self.tap = port
            self.failure = port == nil ? "Раскладка: перехватчик не создан" : nil
            self.tapLoop = CFRunLoopGetCurrent()
            let stopped = self.stopped
            self.lock.unlock()
            DispatchQueue.main.async { [weak self] in self?.onStatusChange?() }
            if let port, !stopped, let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) {
                CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
                self.lock.lock()
                let enabled = !self.stopped && self.recoverTap(port)
                self.lock.unlock()
                if enabled { CFRunLoopRun() }
                CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
                CFMachPortInvalidate(port)
            } else if let port {
                self.lock.lock(); self.retireTap(port); self.lock.unlock()
            }
            self.lock.lock(); self.tap = nil; self.tapLoop = nil; self.thread = nil; self.lock.unlock()
        }
        self.thread = thread
        thread.name = "Pult layout events"
        thread.start()
    }
    private func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        lock.lock(); defer { lock.unlock() }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if pending { cancelPending(replay: false) }
            invalidate()
            if let tap, !stopped { recoverTap(tap) }
            return Unmanaged.passUnretained(event)
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.eventTag { return Unmanaged.passUnretained(event) }
        guard !stopped else { return Unmanaged.passUnretained(event) }
        if IsSecureEventInputEnabled() {
            if pending { cancelPending(replay: false) }
            invalidate()
            return Unmanaged.passUnretained(event)
        }
        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let admission = LayoutInputAdmission.action(type: type, code: code, busy: busy, selection: selectionPending)
        if admission == .ignoreOption { option.reset(); return Unmanaged.passUnretained(event) }
        if admission == .cancelSelection, selectionGate.cancel(generation: generation) {
            generation += 1
            state.reset()
            option.reset()
        }
        if pending && (eventQueue.target != target || LayoutTable.current() != currentLanguage) { invalidate() }
        if pending {
            if LayoutMouseGesture.cancelsPending(type) || eventQueue.count >= eventQueue.limit {
                let recipient = target.pid
                cancelPending()
                if handle(type, event) { post(event, pid: recipient) }
                return nil
            }
            if let copy = event.copy(), eventQueue.append(copy) { return nil }
        }
        return handle(type, event) ? Unmanaged.passUnretained(event) : nil
    }
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard !recording, !IsSecureEventInputEnabled(), let language = LayoutTable.current(), let table else { invalidate(); return true }
        let pid = LayoutFrontmost.shared.pid
        if currentLanguage != language || currentPID != pid { invalidate(); currentLanguage = language; currentPID = pid }
        let flags = event.flags
        if type == .flagsChanged {
            state.modifiersChanged(flags)
            if !flags.intersection([.maskCommand, .maskControl, .maskSecondaryFn]).isEmpty { correction = nil }
            if option.flags(flags, keyCode: UInt16(event.getIntegerValueField(.keyboardEventKeycode))) { manual(language: language) }
            return true
        }
        if type == .keyUp { return true }
        option.cancel()
        guard type == .keyDown else { invalidate(); return true }
        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let stroke = LayoutStroke(code, flags: flags)
        if correction?.plan.released == true {
            if !flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskSecondaryFn]).isEmpty || (code != 51 && !table.isText(stroke)) {
                correction = nil
            } else {
                correction?.plan.append(LayoutReplayStroke(stroke, text: table.isBoundary(stroke) ? table.string([stroke], in: language) : nil))
                if correction?.plan.cancelled == true { correction = nil }
            }
        }
        if let word = state.keyDown(code, flags: flags, table: table), correction == nil {
            let canConvert = LayoutDecision.allowed(auto: auto, excluded: excludedIDs.contains(LayoutFrontmost.shared.bundleID ?? ""), secure: false) && dictionaries.count == 2
            if canConvert, let candidate = LayoutDecision.candidate(word, current: language, table: table), let trigger = event.copy() {
                let boundary = LayoutReplayStroke(stroke, text: table.isBoundary(stroke) ? table.string([stroke], in: language) : nil)
                let job = PendingCorrection(candidate: candidate, token: generation, pid: LayoutFrontmost.shared.pid, plan: LayoutCorrection(word: word, boundary: boundary, now: ProcessInfo.processInfo.systemUptime))
                correction = job
                let operation = eventQueue.begin(target: target, trigger: trigger)
                DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + 0.04) { [weak self] in self?.releaseCorrection(id: job.id, operation: operation) }
                DispatchQueue.main.async { [weak self] in self?.decide(id: job.id) }
                return false
            }
        }
        return true
    }
    private func releaseCorrection(id: UUID, operation: Int) {
        lock.lock(); defer { lock.unlock() }
        guard var job = correction, job.id == id, !job.applying, job.token == generation, pending, operation == self.operation else { return }
        guard !IsSecureEventInputEnabled(), LayoutTable.current() == currentLanguage, LayoutFrontmost.currentPID == job.pid else { invalidate(); return }
        guard job.plan.release(now: ProcessInfo.processInfo.systemUptime) else { return }
        correction = job.plan.cancelled ? nil : job
        let recipient = eventQueue.target
        if let trigger = eventQueue.takeTrigger(operation: operation, current: target), recipient == target { post(trigger, pid: recipient?.pid) }
        finishPending()
    }
    private func decide(id: UUID) {
        lock.lock()
        guard let job = correction, job.id == id else { lock.unlock(); return }
        lock.unlock()
        let should = job.candidate.shouldConvert { [self] text, language in
            dictionaryCache.known(text, language: language) {
                guard let dictionary = dictionaries[language] else { return false }
                return NSSpellChecker.shared.checkSpelling(of: text, startingAt: 0, language: dictionary, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
            }
        }
        lock.lock(); defer { lock.unlock() }
        guard let active = correction, active.id == id else { return }
        guard active.token == generation, active.pid != nil, LayoutFrontmost.currentPID == active.pid, !IsSecureEventInputEnabled(), LayoutTable.current() == active.candidate.language, !stopped else { invalidate(); return }
        if !should {
            correction = nil
            if pending { finishPending() }
            return
        }
        if !pending { eventQueue.begin(target: target) }
        let operation = self.operation
        correction?.applying = true
        let replaced = replaceCorrection(active)
        guard active.token == generation, operation == self.operation, correction?.id == id else { return }
        correction = nil
        if replaced {
            if active.plan.tail.isEmpty { state.corrected(active.plan.word, from: active.candidate.language, space: active.plan.boundary.stroke.code == 49) }
        } else { state.reset() }
        let recipient = eventQueue.target
        if let trigger = eventQueue.takeTrigger(operation: operation, current: target), recipient == target {
            if replaced, let text = active.plan.boundary.text { sendUnicode(text, pid: active.pid) }
            else { post(trigger, pid: active.pid) }
        }
        finishPending()
    }
    private func replaceCorrection(_ job: PendingCorrection) -> Bool {
        guard let table else { return false }
        lock.unlock()
        defer { lock.lock() }
        return job.plan.perform(select: {
            lock.lock(); defer { lock.unlock() }
            guard job.token == generation, !stopped, !IsSecureEventInputEnabled(), LayoutFrontmost.currentPID == job.pid else { return false }
            let language = job.candidate.language.other
            expectedSource = language
            guard table.select(language) else { expectedSource = nil; return false }
            currentLanguage = language
            return true
        }, send: { item in
            lock.lock(); defer { lock.unlock() }
            guard job.token == generation, !stopped, !IsSecureEventInputEnabled(), LayoutFrontmost.currentPID == job.pid else { return false }
            if let text = item.text { sendUnicode(text, pid: job.pid) }
            else { send(item.stroke.code, flags: item.stroke.flags, pid: job.pid) }
            return true
        })
    }
    private func manual(language: LayoutLanguage) {
        guard let replacement = state.manualReplacement(current: language) else { beginSelection(changeCase: false); return }
        let operation = eventQueue.begin(target: target)
        let token = generation
        let pid = LayoutFrontmost.currentPID
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock(); defer { self.lock.unlock() }
            guard self.pending, operation == self.operation else { return }
            guard token == self.generation, pid != nil, LayoutFrontmost.currentPID == pid, LayoutTable.current() == language else { self.invalidate(); return }
            let replaced = self.replace(replacement.word, from: language, trailingSpace: replacement.trailingSpace, target: replacement.target)
            guard operation == self.operation, token == self.generation else { return }
            if replaced {
                self.state.manualCompleted()
            } else { self.state.reset() }
            self.finishPending()
        }
    }
    private func replace(_ word: [LayoutStroke], from language: LayoutLanguage, trailingSpace: Bool, target: LayoutLanguage? = nil) -> Bool {
        guard !IsSecureEventInputEnabled(), let table else { return false }
        let token = generation
        let pid = LayoutFrontmost.currentPID
        lock.unlock()
        defer { lock.lock() }
        return LayoutReplacement(word: word, target: target ?? language.other, trailingSpace: trailingSpace).perform(select: { language in
            lock.lock(); defer { lock.unlock() }
            guard token == generation, !stopped, !IsSecureEventInputEnabled(), LayoutFrontmost.currentPID == pid else { return false }
            expectedSource = language
            guard table.select(language) else { expectedSource = nil; return false }
            currentLanguage = language
            return true
        }, send: { stroke in
            lock.lock(); defer { lock.unlock() }
            guard token == generation, !stopped, !IsSecureEventInputEnabled(), LayoutFrontmost.currentPID == pid else { return false }
            send(stroke.code, flags: stroke.flags, pid: pid)
            return true
        })
    }
    private func beginSelection(changeCase: Bool) {
        guard !busy else { return }
        selectionGate.begin(generation: generation)
        currentLanguage = LayoutTable.current()
        currentPID = target.pid
        let token = generation
        let pid = LayoutFrontmost.currentPID
        let language = LayoutTable.current()
        DispatchQueue.main.async { [weak self] in
            guard let self, let table = self.table else { return }
            let transaction = LayoutSelection(board: self.selectionPasteboard)
            self.selection = transaction
            var outputLanguage: LayoutLanguage?
            transaction.run(valid: { [weak self] in
                guard let self else { return false }
                self.lock.lock(); defer { self.lock.unlock() }
                return !self.stopped && token == self.generation && pid != nil && LayoutFrontmost.currentPID == pid && !IsSecureEventInputEnabled() && LayoutTable.current() == language
            }, send: { [weak self] code in
                guard let self else { return false }
                self.lock.lock(); defer { self.lock.unlock() }
                guard !self.stopped, token == self.generation, !IsSecureEventInputEnabled(), LayoutFrontmost.currentPID == pid, LayoutTable.current() == language else { return false }
                self.send(code, flags: .maskCommand, pid: pid)
                return true
            }, transform: { text in
                if changeCase { return LayoutDecision.invertedCase(text) }
                let language: LayoutLanguage = text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) } ? .russian : .english
                outputLanguage = language.other
                return table.convert(text, from: language)
            }, pasted: { [weak self] in
                guard let self, let outputLanguage else { return }
                self.lock.lock(); defer { self.lock.unlock() }
                guard token == self.generation, !IsSecureEventInputEnabled(), LayoutFrontmost.currentPID == pid else { return }
                if LayoutTable.current() != outputLanguage {
                    self.expectedSource = outputLanguage
                    if table.select(outputLanguage) { self.currentLanguage = outputLanguage }
                    else { self.expectedSource = nil }
                }
            }, completion: { [weak self] in
                guard let self else { return }
                self.lock.lock(); self.selection = nil; self.selectionGate.finish(); self.lock.unlock()
            })
        }
    }
    private func cancelPending(replay: Bool = true) {
        let original = target
        let events = eventQueue.cancel(replay: replay && !IsSecureEventInputEnabled(), current: original)
        generation += 1
        correction = nil
        state.reset()
        option.reset()
        let replayTarget = target
        guard replayTarget.pid == original.pid else { return }
        LayoutEventDelivery.deliver(events, target: replayTarget, current: { IsSecureEventInputEnabled() ? nil : target }) { event, pid in
            post(event, pid: pid)
        }
    }
    private func finishPending() {
        guard !IsSecureEventInputEnabled(), LayoutTable.current() == currentLanguage else { invalidate(); return }
        let original = target
        guard let batch = eventQueue.finishProcessed(operation: operation, current: original) else { return }
        if let trigger = batch.trigger { post(trigger, pid: original.pid) }
        let delivered = LayoutEventDelivery.deliver(batch.events, target: original, current: { IsSecureEventInputEnabled() ? nil : target }) { event, pid in
            if pending { eventQueue.append(event) }
            else if handle(event.type, event), original == target { post(event, pid: pid) }
        }
        if !delivered { invalidate() }
    }
    private func post(_ event: CGEvent, pid: pid_t?) {
        guard let pid else { return }
        switch LayoutEventRoute.route(event.type, pid: pid) {
        case .application(let recipient):
            guard LayoutFrontmost.currentPID == recipient, !IsSecureEventInputEnabled() else { return }
            event.setIntegerValueField(.eventSourceUserData, value: Self.eventTag)
            event.postToPid(recipient)
        case .session:
            event.setIntegerValueField(.eventSourceUserData, value: Self.eventTag)
            event.post(tap: .cgSessionEventTap)
        }
    }
    private func sendUnicode(_ text: String, pid: pid_t?) {
        let characters = Array(text.utf16)
        for down in [true, false] {
            if let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down) {
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: characters.count, unicodeString: characters)
                post(event, pid: pid)
            }
        }
    }
    private func send(_ code: UInt16, flags: CGEventFlags = [], pid: pid_t?) {
        let recipient = pid
        for down in [true, false] {
            if let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) { event.flags = flags; post(event, pid: recipient) }
        }
    }
    @discardableResult private func recoverTap(_ port: CFMachPort) -> Bool {
        let recovered = LayoutTapRecovery.recover(permitted: { AXIsProcessTrusted() && CGPreflightListenEventAccess() }, enable: {
            CGEvent.tapEnable(tap: port, enable: true)
        }, enabled: { CGEvent.tapIsEnabled(tap: port) }, retire: { self.retireTap(port) })
        if recovered { failure = nil; DispatchQueue.main.async { [weak self] in self?.onStatusChange?() } }
        return recovered
    }
    private func retireTap(_ port: CFMachPort) {
        invalidate()
        failure = AXIsProcessTrusted() && CGPreflightListenEventAccess() ? "Раскладка: перехватчик не включился" : "Раскладка: нужны Универсальный доступ и Мониторинг ввода"
        CGEvent.tapEnable(tap: port, enable: false)
        CFMachPortInvalidate(port)
        tap = nil
        if let tapLoop { CFRunLoopStop(tapLoop) }
        tapLoop = nil
        DispatchQueue.main.async { [weak self] in self?.onStatusChange?() }
    }
}

public final class LayoutFrontmost: @unchecked Sendable {
    public static let shared = LayoutFrontmost()
    private let lock = NSLock()
    private var storedPID: pid_t?
    private var storedBundleID: String?
    public static var currentPID: pid_t? {
        Thread.isMainThread ? NSWorkspace.shared.frontmostApplication?.processIdentifier : shared.pid
    }
    public func update() {
        guard Thread.isMainThread else { return }
        let app = NSWorkspace.shared.frontmostApplication
        lock.lock(); storedPID = app?.processIdentifier; storedBundleID = app?.bundleIdentifier; lock.unlock()
    }
    public var pid: pid_t? { lock.lock(); defer { lock.unlock() }; return storedPID }
    public var bundleID: String? { lock.lock(); defer { lock.unlock() }; return storedBundleID }
}
