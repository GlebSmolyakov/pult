@preconcurrency import AppKit
import PultCore
import os

@MainActor public final class ClipboardWatcher {
    private let settings: PultSettings
    private let model: HistoryModel
    private var timer: Timer?
    private var changeCount: Int
    private var lastPrune = Date.distantPast
    private var pending = false
    private var activationObserver: NSObjectProtocol?
    private var currentSource: String?
    private var previousSource: String?
    private var switchedAt: Double?
    public private(set) var stopped = false
    public var onFailure: (() -> Void)?

    public init(settings: PultSettings, model: HistoryModel) {
        self.settings = settings
        self.model = model
        currentSource = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        changeCount = NSPasteboard.general.changeCount
    }

    public func start() {
        guard timer == nil, !stopped else { return }
        changeCount = NSPasteboard.general.changeCount
        currentSource = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            let source = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self else { return }
                self.previousSource = self.currentSource
                self.currentSource = source
                self.switchedAt = ProcessInfo.processInfo.systemUptime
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
        timer?.invalidate()
        timer = nil
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
    }

    deinit { if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) } }

    private func poll() {
        guard !pending else { return }
        let pasteboard = NSPasteboard.general
        let count = pasteboard.changeCount
        let changed = QuietPasteboard.shared.consumeChange(count, previous: &changeCount)
        let due = Date().timeIntervalSince(lastPrune) >= 1
        guard changed || due else { return }
        let source = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let items = changed && !settings.recordingPaused && !QuietPasteboard.shared.shouldSkip(count) ? pasteboard.pasteboardItems ?? [] : []
        let types = items.map { $0.types.map(\.rawValue) }
        let skip = skipReason(types: Set(types.flatMap { $0 } + (pasteboard.types ?? []).map(\.rawValue)), sourceBundleID: source, excluded: Set(settings.excludedBundleIDs))
        let sourceSkip = copySourceSkipReason(current: source, previous: previousSource, switchedAt: switchedAt, now: ProcessInfo.processInfo.systemUptime, excluded: Set(settings.excludedBundleIDs))
        let canRead = !items.isEmpty && skip == nil && sourceSkip == nil
        let maxBytes = settings.maxClipMegabytes * 1024 * 1024
        let maxHistoryBytes = settings.maxHistoryMegabytes * 1024 * 1024
        let retention = settings.retentionDays
        let maxItems = settings.maxItems
        let store = model.store
        pending = true
        lastPrune = Date()
        model.workQueue.async { [weak self, weak model] in
            do {
                if canRead, pasteboard.changeCount == count, !QuietPasteboard.shared.shouldSkip(count) {
                    do {
                        let snapshot = try readSnapshot(types: types, sourceBundleID: source, maxBytes: maxBytes) { index, type in
                            items[index].data(forType: NSPasteboard.PasteboardType(type))
                        }
                        if pasteboard.changeCount == count, !QuietPasteboard.shared.shouldSkip(count), let clip = classify(snapshot) {
                            try store.upsert(clip, source: source)
                        }
                    } catch let reason as SkipReason {
                        Logger(subsystem: "local.pult", category: "clipboard").debug("Clipboard skipped reason=\(String(describing: reason), privacy: .public)")
                    }
                }
                let removed = try store.prune(retentionDays: retention, maxItems: maxItems, maxBytes: maxHistoryBytes)
                let records = changed || removed ? try store.list() : nil
                DispatchQueue.main.async {
                    self?.pending = false
                    if let records { model?.records = records }
                }
            } catch {
                Logger(subsystem: "local.pult", category: "clipboard").error("Clipboard recording stopped: store failure")
                DispatchQueue.main.async { self?.pending = false; self?.stop(); self?.onFailure?() }
            }
        }
    }
}
