@preconcurrency import AppKit
import PultCore
import os

public struct ClipboardReadCandidate {
    public let types: [[String]]
    public let boardTypes: Set<String>
    public let read: (Int, String) -> Data?
    public init(types: [[String]], boardTypes: Set<String>, read: @escaping (Int, String) -> Data?) {
        self.types = types; self.boardTypes = boardTypes; self.read = read
    }
}

public protocol ClipboardWatchPasteboard: AnyObject {
    var count: Int { get }
    func candidate() -> ClipboardReadCandidate
}

private final class SystemClipboardWatchPasteboard: ClipboardWatchPasteboard {
    private let board = NSPasteboard.general
    var count: Int { board.changeCount }
    func candidate() -> ClipboardReadCandidate {
        let items = board.pasteboardItems ?? []
        return ClipboardReadCandidate(types: items.map { $0.types.map(\.rawValue) }, boardTypes: Set((board.types ?? []).map(\.rawValue))) { index, type in
            items[index].data(forType: NSPasteboard.PasteboardType(type))
        }
    }
}

@MainActor public final class ClipboardWatcher {
    private let settings: PultSettings
    private let model: HistoryModel
    private var timer: Timer?
    private var readState: PasteboardReadState
    private var lastPrune = -Double.infinity
    private let board: ClipboardWatchPasteboard
    private let quiet: QuietPasteboard
    private let now: () -> TimeInterval
    private let source: () -> String?
    private let wallNow: () -> Double
    private let enqueue: (@escaping () -> Void) -> Void
    private let deliver: (@escaping () -> Void) -> Void
    private var pending = false
    private var pollID = 0
    private let historyHook: ClipboardHistoryHook
    private var historyRegistration: UUID?
    private var screenshotRegistration: UUID?
    private var activationObserver: NSObjectProtocol?
    private var currentSource: String?
    private var previousSource: String?
    private var switchedAt: Double?
    public private(set) var stopped = false
    public var onFailure: (() -> Void)?

    public init(settings: PultSettings, model: HistoryModel, board: ClipboardWatchPasteboard? = nil, quiet: QuietPasteboard = .shared, historyHook: ClipboardHistoryHook = .shared, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, wallNow: @escaping () -> Double = { Date().timeIntervalSince1970 }, source: @escaping () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }, enqueue: ((@escaping () -> Void) -> Void)? = nil, deliver: @escaping (@escaping () -> Void) -> Void = { body in DispatchQueue.main.async { body() } }) {
        self.settings = settings; self.model = model
        let board = board ?? SystemClipboardWatchPasteboard()
        self.board = board; self.quiet = quiet; self.now = now; self.source = source
        self.enqueue = enqueue ?? { body in model.workQueue.async { body() } }
        self.deliver = deliver
        self.wallNow = wallNow
        currentSource = source()
        readState = PasteboardReadState(count: board.count)
        self.historyHook = historyHook
        historyRegistration = historyHook.register { [weak self] in
            MainActor.assumeIsolated { _ = self?.poll(synchronously: true) }
        }
        screenshotRegistration = historyHook.registerScreenshot { [weak self] source, count, png in
            MainActor.assumeIsolated {
                guard let self, !self.stopped else { return false }
                if let source, self.settings.excludedBundleIDs.contains(source) {
                    self.quiet.record(count)
                }
                return self.poll(synchronously: true, screenshotSource: source, screenshotCount: count, screenshotPNG: png)
            }
        }
    }

    public func start() {
        guard timer == nil, !stopped else { return }
        readState = PasteboardReadState(count: board.count)
        currentSource = source()
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            let source = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self else { return }
                self.previousSource = self.currentSource
                self.currentSource = source
                self.switchedAt = self.now()
            }
        }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    public func stop() {
        stopped = true
        if let historyRegistration { historyHook.unregister(historyRegistration) }
        if let screenshotRegistration { historyHook.unregister(screenshotRegistration) }
        historyRegistration = nil
        timer?.invalidate()
        timer = nil
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
    }

    deinit {
        if let historyRegistration { historyHook.unregister(historyRegistration) }
        if let screenshotRegistration { historyHook.unregister(screenshotRegistration) }
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
    }

    public func poll() { poll(synchronously: false) }

    @discardableResult private func poll(synchronously: Bool, screenshotSource: String? = nil, screenshotCount: Int? = nil, screenshotPNG: Data? = nil) -> Bool {
        guard (!pending || synchronously), !stopped else { return false }
        let count = board.count
        guard screenshotCount == nil || screenshotCount == count else { return false }
        let isScreenshot = screenshotPNG != nil
        let changed = readState.observe(count, quiet: quiet) || isScreenshot
        let due = now() - lastPrune >= 1
        guard changed || due else { return false }
        let source = isScreenshot ? screenshotSource : source()
        let candidate = changed && !settings.recordingPaused && !quiet.shouldSkip(count) ? board.candidate() : nil
        let types = candidate?.types ?? []
        let skip = skipReason(types: Set(types.flatMap { $0 }).union(candidate?.boardTypes ?? []), sourceBundleID: source, excluded: Set(settings.excludedBundleIDs))
        let sourceSkip = isScreenshot ? nil : copySourceSkipReason(current: source, previous: previousSource, switchedAt: switchedAt, now: now(), excluded: Set(settings.excludedBundleIDs))
        let canRead = !types.isEmpty && skip == nil && sourceSkip == nil
        let deferredAtPoll = changed && candidate == nil && !settings.recordingPaused
        let maxBytes = settings.maxClipMegabytes * 1024 * 1024
        let maxHistoryBytes = settings.maxHistoryMegabytes * 1024 * 1024
        let retention = settings.retentionDays
        let maxItems = settings.maxItems
        let store = model.store
        let timestamp = wallNow()
        pending = true
        lastPrune = now()
        pollID += 1
        let id = pollID
        let work: () throws -> (Bool, [ClipRecord]?, Bool) = { [board, quiet] in
            var storedID: Int64?
            var deferred = deferredAtPoll || quiet.shouldSkip(count)
            if canRead, board.count == count {
                deferred = deferred || quiet.shouldSkip(count)
                if !deferred {
                    do {
                        let snapshot = try readSnapshot(types: types, sourceBundleID: source, maxBytes: maxBytes) { index, type in
                            candidate?.read(index, type)
                        }
                        deferred = quiet.shouldSkip(count)
                        let expected = screenshotPNG.map { Snapshot(items: [SnapshotItem(reps: [Representation(type: "public.png", data: $0)])], sourceBundleID: source) }
                        if board.count == count, !deferred, expected == nil || expected == snapshot, let clip = classify(snapshot) {
                            storedID = try store.upsert(clip, source: source, now: timestamp)
                        }
                    } catch let reason as SkipReason {
                        Logger(subsystem: "local.pult", category: "clipboard").debug("Clipboard skipped reason=\(String(describing: reason), privacy: .public)")
                    }
                }
            }
            deferred = deferred || quiet.shouldSkip(count)
            let wasDeferred = deferred
            let removed = try store.prune(now: timestamp, retentionDays: retention, maxItems: maxItems, maxBytes: maxHistoryBytes)
            let records = changed || removed ? try store.list() : nil
            return (wasDeferred, records, storedID.map { id in records?.contains(where: { $0.id == id }) == true } ?? false)
        }
        var recorded = false
        let finish: (Result<(Bool, [ClipRecord]?, Bool), Error>) -> Void = { [weak self, weak model] result in
            guard let self, self.pollID == id else { return }
            self.pending = false
            switch result {
            case .success(let (deferred, records, stored)):
                recorded = stored
                if changed { self.readState.complete(count, deferred: deferred) }
                if let records { model?.records = records }
            case .failure:
                Logger(subsystem: "local.pult", category: "clipboard").error("Clipboard recording stopped: store failure")
                self.stop()
                self.onFailure?()
            }
        }
        if synchronously {
            finish(Result { try model.workQueue.sync(execute: work) })
        } else {
            enqueue { [deliver] in
                let result = Result(catching: work)
                deliver { finish(result) }
            }
        }
        return recorded
    }
}
