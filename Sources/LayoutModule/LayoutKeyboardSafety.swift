import Foundation
import Synchronization

public struct LayoutDecisionDeadline {
    public static let interval: TimeInterval = 0.15
    private let now: () -> TimeInterval
    private var id: UUID?
    private var deadline: TimeInterval = 0
    private var started = false
    private var lastLog: TimeInterval?
    public init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }
    public var remaining: TimeInterval? { id != nil && !started ? max(0, deadline - now()) : nil }
    public var expired: Bool { remaining == 0 }
    public mutating func begin(id: UUID) {
        self.id = id
        started = false
        deadline = now() + Self.interval
    }
    public mutating func start(id: UUID, keepDeadline: Bool = false) -> Bool {
        guard self.id == id, !expired else { return false }
        started = !keepDeadline
        return true
    }
    public mutating func cancel() { id = nil }
    public mutating func shouldLogRelease() -> Bool {
        let time = now()
        guard lastLog.map({ time - $0 >= 1 }) ?? true else { return false }
        lastLog = time
        return true
    }
}

public final class LayoutTapShutdown {
    private let requested = Atomic<Bool>(false)
    private let lock = NSLock()
    private var epoch = 0
    private var loop: CFRunLoop?
    private var service: (() -> Void)?
    public init() {}
    public var isRequested: Bool { requested.load(ordering: .acquiring) }
    public func connect(loop: CFRunLoop, service: @escaping () -> Void) {
        lock.lock()
        self.loop = loop
        self.service = service
        lock.unlock()
        if isRequested { wake() }
    }
    public func disconnect() {
        lock.lock()
        loop = nil
        service = nil
        lock.unlock()
    }
    public func begin() {
        lock.lock()
        epoch += 1
        requested.store(true, ordering: .releasing)
        lock.unlock()
        wake()
    }
    public func cancel(after reset: @escaping () -> Void, completion: @escaping () -> Void = {}) {
        lock.lock()
        let token = epoch
        lock.unlock()
        let cancel = {
            self.lock.lock()
            if self.epoch == token {
                reset()
                self.requested.store(false, ordering: .releasing)
            }
            self.lock.unlock()
            completion()
        }
        if !perform(cancel) { cancel() }
    }
    @discardableResult public func finish(timeout: TimeInterval = 1) -> Bool {
        begin()
        let completed = DispatchSemaphore(value: 0)
        guard perform({
            CFRunLoopStop(CFRunLoopGetCurrent())
            completed.signal()
        }) else { return true }
        return completed.wait(timeout: .now() + timeout) == .success
    }
    @discardableResult private func perform(_ completion: @escaping () -> Void) -> Bool {
        lock.lock()
        let loop = self.loop
        let service = self.service
        lock.unlock()
        guard let loop, let service else { return false }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) {
            service()
            completion()
        }
        CFRunLoopWakeUp(loop)
        return true
    }
    public func wake(after delay: TimeInterval = 0) {
        lock.lock()
        let loop = self.loop
        let service = self.service
        lock.unlock()
        guard let loop, let service else { return }
        if delay == 0 {
            CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue, service)
        } else {
            let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + delay, 0, 0, 0) { _ in service() }
            CFRunLoopAddTimer(loop, timer, .commonModes)
        }
        CFRunLoopWakeUp(loop)
    }
}

public enum LayoutEmergencyRelease {
    public static func drain<Event>(queue: inout LayoutEventQueue<Event>, retained: inout LayoutRetainedQueue<Event>, secure: () -> Bool, send: (Event, Int32) -> Void) {
        let older = retained.takeForEmergencyRelease()
        let target = queue.target ?? LayoutEventTarget(pid: nil, generation: 0)
        let events = queue.cancel(replay: true, current: target)
        if let older, let pid = older.recipient.pid {
            for event in older.events where !secure() { send(event, pid) }
        }
        if let pid = target.pid {
            for event in events where !secure() { send(event, pid) }
        }
    }
}
