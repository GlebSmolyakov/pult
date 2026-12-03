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
    public static func preservesTyping(_ type: CGEventType) -> Bool { type == .scrollWheel }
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
    public var hasEvents: Bool { trigger != nil || !events.isEmpty }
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
        guard target == current, current.pid != nil else {
            if target?.pid != current.pid || current.pid == nil { _ = cancel(replay: false, current: current) }
            return nil
        }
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
        guard target == current, current.pid != nil else {
            if target?.pid != current.pid || current.pid == nil { _ = cancel(replay: false, current: current) }
            return nil
        }
        let result = (trigger.map { [$0] } ?? []) + events
        trigger = nil
        target = nil
        events.removeAll()
        count = 0
        isPending = false
        return result
    }
    public mutating func cancel(replay: Bool, current: LayoutEventTarget) -> [Event] {
        let result = replay && target?.pid == current.pid && current.pid != nil ? (trigger.map { [$0] } ?? []) + events : []
        operation += 1
        trigger = nil
        target = nil
        events.removeAll()
        count = 0
        isPending = false
        return result
    }
}

public struct LayoutActivation: Equatable {
    public let pid: Int32?
    public let epoch: Int
    public init(pid: Int32?, epoch: Int) { self.pid = pid; self.epoch = epoch }
    public func recipient(for event: CGEvent) -> LayoutActivation {
        let target = event.getIntegerValueField(.eventTargetUnixProcessID)
        return LayoutActivation(pid: target > 0 && target <= Int32.max ? Int32(target) : nil, epoch: epoch)
    }
    public func retainedRecipient(for event: CGEvent) -> LayoutActivation {
        let destination = recipient(for: event)
        return LayoutActivation(pid: destination.pid ?? pid, epoch: epoch)
    }
    public func acceptsTyping(_ event: CGEvent) -> Bool {
        guard let target = recipient(for: event).pid else { return true }
        return target == pid
    }
}

public struct LayoutActivationGate {
    public private(set) var waiting = false
    public init() {}
    public mutating func permits(_ event: CGEvent, activation: LayoutActivation, retained: Bool, interrupted: Bool = false) -> Bool {
        guard !waiting else { return false }
        if !activation.acceptsTyping(event) || !retained && interrupted && activation.recipient(for: event).pid == nil {
            waiting = true
            return false
        }
        return true
    }
    public mutating func confirmed() { waiting = false }
}

public struct LayoutRetainedQueue<Event> {
    public private(set) var operation = 0
    public private(set) var isPending = false
    private var recipient: LayoutActivation?
    private var events: [Event] = []
    private let report: (LayoutEmptyWordReason) -> Void
    public init(report: @escaping (LayoutEmptyWordReason) -> Void = LayoutDiagnostics.emitReset) { self.report = report }
    public mutating func begin(_ events: [Event], recipient: LayoutActivation) -> Int? {
        guard !isPending, !events.isEmpty, recipient.pid != nil else { return nil }
        operation += 1
        self.recipient = recipient
        self.events = events
        isPending = true
        return operation
    }
    public mutating func append(_ event: Event, recipient: LayoutActivation, state: inout LayoutTypingState) -> Bool {
        guard isPending else { return false }
        state.reset(reason: .activationRetained)
        guard validate(recipient: recipient) else { return false }
        events.append(event)
        return true
    }
    @discardableResult public mutating func validate(recipient: LayoutActivation) -> Bool {
        guard isPending else { return false }
        guard self.recipient == recipient else { cancel(reason: .replayRejected); return false }
        return true
    }
    public mutating func finish(operation: Int, recipient: LayoutActivation) -> (recipient: LayoutActivation, events: [Event])? {
        guard isPending, self.operation == operation, validate(recipient: recipient), let stored = self.recipient else { return nil }
        let result = (stored, events)
        self.recipient = nil
        events.removeAll()
        isPending = false
        return result
    }
    public mutating func takeForEmergencyRelease() -> (recipient: LayoutActivation, events: [Event])? {
        defer { cancel() }
        guard isPending, let recipient else { return nil }
        return (recipient, events)
    }
    public mutating func cancel(reason: LayoutEmptyWordReason = .eventQueueCancelled) {
        if !events.isEmpty { report(reason) }
        operation += 1
        recipient = nil
        events.removeAll()
        isPending = false
    }
}

public enum LayoutEventDelivery {
    @discardableResult public static func deliverRetained<Event>(_ events: [Event], pid: Int32?, operation: Int, currentOperation: () -> Int, isMainThread: () -> Bool, secure: () -> Bool, currentPID: () -> Int32?, activationEpoch: Int = 0, currentActivationEpoch: () -> Int = { 0 }, send: (Event, Int32) -> Void) -> Bool {
        guard let pid, isMainThread() else { return false }
        for event in events {
            guard currentOperation() == operation, !secure(), currentPID() == pid, currentActivationEpoch() == activationEpoch else { return false }
            send(event, pid)
        }
        return true
    }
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
    public static func action(type: CGEventType, code: UInt16, flags: CGEventFlags = [], busy: Bool, selection: Bool, correction: Bool = false, applying: Bool = false) -> Self {
        if busy, applying, !selection, type == .keyDown || type == .keyUp || type == .flagsChanged { return .normal }
        if busy, type == .flagsChanged {
            if !selection, [54, 55, 59, 62].contains(code) || isModifierRelease(code: code, flags: flags) { return .normal }
            return isModifierRelease(code: code, flags: flags) ? .passRelease : .cancelOperation
        }
        if busy, !correction, type == .keyUp { return .passRelease }
        if selection, type == .keyDown || LayoutMouseGesture.cancelsPending(type) { return .cancelSelection }
        if busy, type == .keyDown, !flags.intersection([.maskCommand, .maskControl]).isEmpty { return .cancelOperation }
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
