import Foundation

public final class ClipboardHistoryHook: @unchecked Sendable {
    public static let shared = ClipboardHistoryHook()
    private let lock = NSLock()
    private var registration: UUID?
    private var handler: (() -> Void)?
    private var screenshotRegistration: UUID?
    private var screenshotHandler: ((String?, Int, Data) -> Bool)?

    public init() {}

    public func register(_ handler: @escaping () -> Void) -> UUID {
        lock.lock(); defer { lock.unlock() }
        let id = UUID()
        registration = id
        self.handler = handler
        return id
    }

    public func unregister(_ id: UUID) {
        lock.lock(); defer { lock.unlock() }
        if screenshotRegistration == id {
            screenshotRegistration = nil
            screenshotHandler = nil
        }
        guard registration == id else { return }
        registration = nil
        handler = nil
    }

    public func registerScreenshot(_ handler: @escaping (String?, Int, Data) -> Bool) -> UUID {
        lock.lock(); defer { lock.unlock() }
        let id = UUID()
        screenshotRegistration = id
        screenshotHandler = handler
        return id
    }

    public func captureScreenshot(sourceBundleID: String?, changeCount: Int, png: Data) -> Bool {
        lock.lock()
        let handler = screenshotHandler
        lock.unlock()
        return handler?(sourceBundleID, changeCount, png) ?? false
    }

    public func captureCurrent() {
        lock.lock()
        let handler = handler
        lock.unlock()
        handler?()
    }
}
