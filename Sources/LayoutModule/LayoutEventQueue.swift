import CoreGraphics
import IOKit.hidsystem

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
    case passRelease, cancelOperation, cancelSelection, normal
    public static func isModifierRelease(code: UInt16, flags: CGEventFlags) -> Bool {
        let mask: CGEventFlags
        let sides: (left: UInt32, right: UInt32, leftCode: UInt16)
        switch code {
        case 54, 55: mask = .maskCommand; sides = (UInt32(NX_DEVICELCMDKEYMASK), UInt32(NX_DEVICERCMDKEYMASK), 55)
        case 56, 60: mask = .maskShift; sides = (UInt32(NX_DEVICELSHIFTKEYMASK), UInt32(NX_DEVICERSHIFTKEYMASK), 56)
        case 58, 61: mask = .maskAlternate; sides = (UInt32(NX_DEVICELALTKEYMASK), UInt32(NX_DEVICERALTKEYMASK), 58)
        case 59, 62: mask = .maskControl; sides = (UInt32(NX_DEVICELCTLKEYMASK), UInt32(NX_DEVICERCTLKEYMASK), 59)
        case 63: return !flags.contains(.maskSecondaryFn)
        default: return false
        }
        guard flags.contains(mask) else { return true }
        let physical = flags.rawValue & UInt64(sides.left | sides.right)
        guard physical != 0 else { return false }
        return physical & UInt64(code == sides.leftCode ? sides.left : sides.right) == 0
    }
    public static func action(type: CGEventType, code: UInt16, flags: CGEventFlags = [], busy: Bool, selection: Bool, correction: Bool = false) -> Self {
        if busy, type == .flagsChanged {
            return isModifierRelease(code: code, flags: flags) ? .passRelease : .cancelOperation
        }
        if busy, !correction, type == .keyUp { return .passRelease }
        if selection, type == .keyDown || LayoutMouseGesture.cancelsPending(type) { return .cancelSelection }
        if busy, !correction, type == .keyDown { return .cancelOperation }
        return .normal
    }
}

public struct LayoutSelectionGate {
    public private(set) var pending = false
    public private(set) var id = 0
    private var generation = 0
    private var cancelled = false
    public init() {}
    @discardableResult public mutating func begin(generation: Int) -> Bool {
        guard !pending else { return false }
        pending = true
        id += 1
        cancelled = false
        self.generation = generation
        return true
    }
    public mutating func cancel(generation: Int) -> Bool {
        guard pending, !cancelled, self.generation == generation else { return false }
        cancelled = true
        return true
    }
    public mutating func prepare(id: Int, generation: Int) -> Bool {
        guard pending, self.id == id else { return false }
        guard self.generation == generation, !cancelled else { finish(id: id); return false }
        return true
    }
    @discardableResult public mutating func finish(id: Int? = nil) -> Bool {
        guard pending, id == nil || self.id == id else { return false }
        pending = false
        return true
    }
}
