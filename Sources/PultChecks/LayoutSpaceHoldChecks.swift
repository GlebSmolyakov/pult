import AppKit
import LayoutModule
import PultCore

@MainActor func layoutSpaceHoldChecks() throws {
    let table = try LayoutTable()
    func deliveredText(armed: Bool) throws -> String {
        let rig = LayoutSpaceHoldRig(armed: armed)
        var typing = LayoutTypingState()
        var text = ""
        rig.pipeline = { event in
            guard event.type == .keyDown else { return true }
            let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if let word = typing.keyDown(code, flags: event.flags, table: table, language: .english), !word.isEmpty,
               LayoutDecision.shouldConvert(word, current: .english, table: table, known: { $0 == "привет" && $1 == .russian }) {
                text = table.string(word, in: .russian)
            }
            text += table.string([LayoutStroke(code)], in: .english)
            return true
        }
        let strokes = try require(table.strokes(for: "ghbdtn ", in: .english))
        for (index, stroke) in strokes.enumerated() {
            try rig.key(stroke.code, down: true, at: Double(index) * 0.1)
            try rig.key(stroke.code, down: false, at: Double(index) * 0.1 + 0.05)
        }
        return text
    }
    expectEqual(try deliveredText(armed: true), try deliveredText(armed: false))
    expectEqual(try deliveredText(armed: true), "привет ")

    let overlap = LayoutSpaceHoldRig()
    try overlap.key(49, down: true, at: 0)
    try overlap.key(11, down: true, at: 0.05)
    try overlap.key(49, down: false, at: 0.07)
    try overlap.key(11, down: false, at: 0.09)
    expectEqual(overlap.keys, ["↓49", "↓11", "↑49", "↑11"])
    expectEqual(overlap.mic, [])
    expectEqual(Array(overlap.ownEvents.prefix(2)), [true, true])

    let held = LayoutSpaceHoldRig()
    try held.key(49, down: true, at: 0)
    expectEqual(held.deadline, 0.25)
    held.fire(at: 0.25)
    try held.key(49, down: false, at: 0.8)
    expectEqual(held.keys, [])
    expectEqual(held.mic, [true, false])

    for flags: CGEventFlags in [.maskControl, .maskCommand, .maskShift, .maskAlternate] {
        func modified(armed: Bool) throws -> [String] {
            let rig = LayoutSpaceHoldRig(armed: armed)
            try rig.key(49, down: true, at: 0, flags: flags)
            try rig.key(49, down: false, at: 0.1)
            return rig.keys
        }
        expectEqual(try modified(armed: true), try modified(armed: false))
    }

    let secure = LayoutSpaceHoldRig()
    try secure.key(49, down: true, at: 0)
    secure.now = 0.1
    secure.hold.reset()
    expectEqual(secure.keys, ["↓49"])
    expectEqual(secure.mic, [])
    expectEqual(secure.pipelineKeys, [])

    let hiddenSecure = LayoutSpaceHoldRig()
    try hiddenSecure.key(49, down: true, at: 0)
    hiddenSecure.secure = true
    hiddenSecure.fire(at: 0.25)
    expectEqual(hiddenSecure.keys, ["↓49"])
    expectEqual(hiddenSecure.mic, [])
    expectEqual(hiddenSecure.pipelineKeys, [])

    let availability = LayoutSpaceHoldRig()
    availability.hold.setAvailable(true)
    check(availability.center.isAvailable)
    try availability.key(49, down: true, at: 0)
    availability.hold.setAvailable(false)
    check(!availability.center.isAvailable)
    expectEqual(availability.keys, ["↓49"])

    for repeatFlag in [false, true] {
        let rig = LayoutSpaceHoldRig()
        try rig.key(49, down: true, at: 0)
        try rig.key(49, down: true, at: 0.1, autorepeat: repeatFlag)
        rig.fire(at: 0.25)
        try rig.key(49, down: true, at: 0.4, autorepeat: repeatFlag)
        try rig.key(49, down: false, at: 0.8)
        expectEqual(rig.keys, [])
        expectEqual(rig.mic, [true, false])
    }

    let stopped = LayoutSpaceHoldRig()
    try stopped.key(49, down: true, at: 0)
    stopped.center.disarm()
    stopped.fire(at: 0.25)
    expectEqual(stopped.keys, ["↓49"])
    expectEqual(stopped.mic, [])

    let stoppedTyping = LayoutSpaceHoldRig()
    try stoppedTyping.key(49, down: true, at: 0)
    stoppedTyping.center.disarm()
    try stoppedTyping.key(11, down: true, at: 0.1)
    expectEqual(stoppedTyping.keys, ["↓49", "↓11"])

    let late = LayoutSpaceHoldRig()
    try late.key(49, down: true, at: 0)
    try late.key(49, down: false, at: 0.8)
    late.fire(at: 0.9)
    expectEqual(late.keys, [])
    expectEqual(late.mic, [])

    let interrupted = LayoutSpaceHoldRig()
    try interrupted.key(49, down: true, at: 0)
    interrupted.fire(at: 0.25)
    interrupted.hold.reset()
    expectEqual(interrupted.mic, [true, false])
    expectEqual(interrupted.keys, [])

    let early = LayoutSpaceHoldRig()
    try early.key(49, down: true, at: 0)
    early.fire(at: 0.1)
    expectEqual(early.mic, [])
    expectEqual(early.deadline, 0.25)
    early.fire(at: 0.25)
    expectEqual(early.mic, [true])
    early.hold.setAvailable(false)
    expectEqual(early.mic, [true, false])

    let stale = LayoutSpaceHoldRig()
    try stale.key(49, down: true, at: 0)
    let oldTimer = try require(stale.timer)
    try stale.key(49, down: false, at: 0.05)
    try stale.key(49, down: true, at: 0.1)
    stale.now = 0.3
    oldTimer()
    expectEqual(stale.mic, [])
    stale.fire(at: 0.35)
    expectEqual(stale.mic, [true])

    var idleClockReads = 0
    var idleRecipientReads = 0
    let idle = LayoutSpaceHold(center: SpaceHoldCenter(), now: { idleClockReads += 1; return 0 }, schedule: { _, _ in
        check(false, "idle interception must not schedule a timer")
        return {}
    }, serialize: { $0() }, pipeline: { _ in check(false); return true }, send: { _, _ in check(false) })
    let idleEvent = try require(CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true))
    func idleRecipient() -> Int32? { idleRecipientReads += 1; return 100 }
    check(!idle.receive(.keyDown, idleEvent, pid: idleRecipient()))
    expectEqual(idleClockReads, 0)
    expectEqual(idleRecipientReads, 0)

    for type: CGEventType in [.flagsChanged, .leftMouseDown, .rightMouseDown] {
        let rig = LayoutSpaceHoldRig()
        try rig.key(49, down: true, at: 0)
        let event = try require(CGEvent(keyboardEventSource: nil, virtualKey: 56, keyDown: true))
        event.type = type
        rig.receive(event)
        expectEqual(rig.pipelineKeys.first, "↓49")
        rig.fire(at: 0.3)
        expectEqual(rig.mic, [])
    }

    let queued = LayoutSpaceHoldRig()
    var queue = LayoutEventQueue<CGEvent>()
    let target = LayoutEventTarget(pid: 100, generation: 1)
    queued.pipeline = { event in
        if queue.isPending { _ = queue.append(event.copy()!); return false }
        if event.type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == 49 {
            queue.begin(target: target, trigger: event.copy()!)
            return false
        }
        return true
    }
    try queued.key(49, down: true, at: 0)
    try queued.key(11, down: true, at: 0.05)
    try queued.key(49, down: false, at: 0.07)
    try queued.key(11, down: false, at: 0.09)
    expectEqual(queued.keys, [])
    for event in try require(queue.finish(operation: queue.operation, current: target)) { queued.deliver(event) }
    expectEqual(queued.keys, ["↓49", "↓11", "↑49", "↑11"])
}

private final class LayoutSpaceHoldRig {
    let center = SpaceHoldCenter(deliver: { $0() })
    var now: TimeInterval = 0
    var deadline: TimeInterval?
    var timer: (() -> Void)?
    var keys: [String] = []
    var pipelineKeys: [String] = []
    var ownEvents: [Bool] = []
    var mic: [Bool] = []
    var secure = false
    var pipeline: (CGEvent) -> Bool = { _ in true }
    lazy var hold = LayoutSpaceHold(center: center, now: { self.now }, schedule: { deadline, work in
        self.deadline = deadline
        self.timer = work
        return { self.timer = nil; self.deadline = nil }
    }, serialize: { $0() }, secure: { self.secure }, pipeline: { event in
        self.process(event)
    }, send: { event, _ in self.deliver(event) })

    init(armed: Bool = true) {
        if armed { center.arm { [weak self] in self?.mic.append($0) } }
    }
    func process(_ event: CGEvent) -> Bool {
        pipelineKeys.append(label(event))
        return pipeline(event)
    }
    func key(_ code: UInt16, down: Bool, at: TimeInterval, flags: CGEventFlags = [], autorepeat: Bool = false) throws {
        now = at
        let event = try require(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down))
        event.flags = flags
        event.setIntegerValueField(.keyboardEventAutorepeat, value: autorepeat ? 1 : 0)
        receive(event)
    }
    func receive(_ event: CGEvent) {
        if !hold.receive(event.type, event, pid: 100), process(event) { deliver(event) }
    }
    func fire(at: TimeInterval) { now = at; timer?() }
    func deliver(_ event: CGEvent) { keys.append(label(event)); ownEvents.append(LayoutModule.isOwnEvent(event)) }
    func label(_ event: CGEvent) -> String {
        "\(event.type == .keyDown ? "↓" : "↑")\(event.getIntegerValueField(.keyboardEventKeycode))"
    }
}
