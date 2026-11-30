import Foundation

public final class ClipboardHistoryHook: @unchecked Sendable {
    public static let shared = ClipboardHistoryHook()
    private let lock = NSLock()
    private var registration: UUID?
    private var handler: (() -> Void)?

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
        guard registration == id else { return }
        registration = nil
        handler = nil
    }

    public func captureCurrent() {
        lock.lock()
        let handler = handler
        lock.unlock()
        handler?()
    }
}
