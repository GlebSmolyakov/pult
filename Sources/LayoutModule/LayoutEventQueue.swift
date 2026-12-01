import CoreGraphics

public struct LayoutEventTarget: Equatable {
    public let pid: Int32?
    public let generation: Int
    public init(pid: Int32?, generation: Int) { self.pid = pid; self.generation = generation }
}

public enum LayoutMouseGesture {
    public static let types: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .leftMouseUp, .rightMouseUp, .otherMouseUp, .scrollWheel]
    public static func cancelsPending(_ type: CGEventType) -> Bool { types.contains(type) }
}

public enum LayoutEventRoute: Equatable {
    case application(Int32)
    case session
    public static func route(_ type: CGEventType, pid: Int32) -> LayoutEventRoute {
        LayoutMouseGesture.types.contains(type) ? .session : .application(pid)
    }
}

public struct LayoutEventQueue<Event> {
    public private(set) var isPending = false
    public private(set) var operation = 0
    public private(set) var count = 0
    public private(set) var target: LayoutEventTarget?
    private var trigger: Event?
    private var events: [Event] = []
    public let limit: Int
    public init(limit: Int = 256) { self.limit = limit }
    @discardableResult public mutating func begin(target: LayoutEventTarget, trigger: Event? = nil) -> Int {
        precondition(!isPending)
        operation += 1
        isPending = true
        self.target = target
        self.trigger = trigger
        return operation
    }
    @discardableResult public mutating func append(_ event: Event) -> Bool {
        guard isPending, count < limit else { return false }
        events.append(event)
        count += 1
        return true
    }
    public mutating func takeTrigger(operation: Int, current: LayoutEventTarget) -> Event? {
        guard isPending, operation == self.operation else { return nil }
        guard target == current, current.pid != nil else { _ = cancel(replay: false, current: current); return nil }
        defer { trigger = nil }
        return trigger
    }
    public mutating func finishProcessed(operation: Int, current: LayoutEventTarget) -> (trigger: Event?, events: [Event])? {
        let processed = takeTrigger(operation: operation, current: current)
        guard let events = finish(operation: operation, current: current) else { return nil }
        return (processed, events)
    }
    public mutating func finish(operation: Int, current: LayoutEventTarget) -> [Event]? {
        guard isPending, operation == self.operation else { return nil }
        guard target == current, current.pid != nil else { _ = cancel(replay: false, current: current); return nil }
        let result = (trigger.map { [$0] } ?? []) + events
        trigger = nil
        target = nil
        events.removeAll()
        count = 0
        isPending = false
        return result
    }
    public mutating func cancel(replay: Bool, current: LayoutEventTarget) -> [Event] {
        let result = replay && target == current && current.pid != nil ? (trigger.map { [$0] } ?? []) + events : []
        operation += 1
        trigger = nil
        target = nil
        events.removeAll()
        count = 0
        isPending = false
        return result
    }
}

public enum LayoutEventDelivery {
    @discardableResult public static func deliver<Event>(_ events: [Event], target: LayoutEventTarget, current: () -> LayoutEventTarget?, send: (Event, Int32) -> Void) -> Bool {
        guard let pid = target.pid else { return false }
        for event in events {
            guard current() == target else { return false }
            send(event, pid)
        }
        return true
    }
}

public enum LayoutInputAdmission: Equatable {
    case ignoreOption, cancelSelection, normal
    public static func action(type: CGEventType, code: UInt16, busy: Bool, selection: Bool) -> Self {
        if busy, type == .flagsChanged, [58, 61].contains(code) { return .ignoreOption }
        if selection, type == .keyDown || type == .flagsChanged || LayoutMouseGesture.cancelsPending(type) { return .cancelSelection }
        return .normal
    }
}

public struct LayoutSelectionGate {
    public private(set) var pending = false
    private var generation = 0
    private var cancelled = false
    public init() {}
    @discardableResult public mutating func begin(generation: Int) -> Bool {
        guard !pending else { return false }
        pending = true
        cancelled = false
        self.generation = generation
        return true
    }
    public mutating func cancel(generation: Int) -> Bool {
        guard pending, !cancelled, self.generation == generation else { return false }
        cancelled = true
        return true
    }
    public mutating func finish() { pending = false }
}
