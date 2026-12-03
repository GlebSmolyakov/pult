import Foundation
import BrathCore
import BrathArt
import BrathProtocol

public enum BrathHome: Equatable {
    case notch(CGRect), menuBar
}

public enum BrathSide: Equatable {
    case left, right
}

public enum BrathCue: Equatable {
    case pose(BrathPose), glow(BrathGlowEvent), expand, collapse, hide, show
    case peek(BrathSide), hideBehindNotch
}

public final class BrathDirector {
    public static func home(screens: [(frame: CGRect, notch: CGRect?)]) -> BrathHome {
        for screen in screens {
            if let notch = screen.notch, !notch.isEmpty, screen.frame.contains(notch) {
                return .notch(notch)
            }
        }
        return .menuBar
    }

    public private(set) var life: BrathLife
    public private(set) var asleep = false
    private var gate = BrathReactionGate()
    private var peek: BrathPeek
    private var lastTime: TimeInterval
    private var awakeTime: TimeInterval = 0
    private var nextPeek: TimeInterval
    private var peekUntil: TimeInterval?
    private var reactionUntil: TimeInterval?
    private var side: BrathSide?
    private var nextSide: BrathSide = .left
    private var locked = false
    private var started = false
    private var expanded = false
    private var inside = false
    private var hoverChanged: TimeInterval?
    private var immediatePeekPending: Bool
    private var lastInput: TimeInterval?
    private var playfulPeek = 0

    public init(life: BrathLife, now: TimeInterval, peek: BrathPeek = BrathPeek(), peekImmediately: Bool = false) {
        self.life = life
        immediatePeekPending = peekImmediately
        lastTime = now
        var schedule = peek
        nextPeek = schedule.next(now: 0, sad: life.isSad)
        self.peek = schedule
    }

    public func handle(_ event: BrathEvent, at now: TimeInterval) -> [BrathCue] {
        guard event != .quit, now.isFinite else { return [] }
        advance(to: now)
        lastInput = now
        var cues: [BrathCue] = []
        if asleep && !locked {
            asleep = false
            cues.append(.pose(idlePose))
        }
        let reaction = gate.react(to: event, at: now)
        guard reaction != .none else { return cues }
        switch event {
        case .copied: life.feed(at: now)
        case .snapped: life.attention(.snap, at: now)
        case .layoutFixed, .quit: break
        }
        guard !locked else { return cues }
        started = true
        if side == nil && !expanded { cues += reveal() }
        let duration: TimeInterval
        switch reaction {
        case .eat: duration = 1.5
        case .squint: duration = 1
        case .hop: duration = 0.6
        case .chew, .none: duration = 0.8
        }
        reactionUntil = awakeTime + duration
        peekUntil = reactionUntil
        switch reaction {
        case .eat(let glow):
            cues.append(.pose(.eat(frame: 0)))
            if glow { cues.append(.glow(.eat)) }
        case .chew: cues.append(.pose(.eat(frame: 0)))
        case .squint: cues += [.pose(.squint), .glow(.snap)]
        case .hop: cues.append(.pose(.hop(frame: 0)))
        case .none: break
        }
        return cues
    }

    public func tick(now: TimeInterval, idleSeconds: TimeInterval, locked: Bool) -> [BrathCue] {
        guard now.isFinite else { return [] }
        var cues: [BrathCue] = []
        if !started { started = true; cues.append(.hideBehindNotch) }
        let eventIdle = lastInput.map { max(0, now - $0) } ?? .infinity
        let sleeping = locked || min(idleSeconds, eventIdle) >= 300
        let wasAsleep = asleep
        asleep = sleeping || wasAsleep
        advance(to: now)
        asleep = sleeping
        if locked != self.locked {
            self.locked = locked
            cues.append(locked ? .hide : .show)
            if locked {
                if expanded { cues.append(.collapse) }
                expanded = false
                inside = false
                hoverChanged = nil
                side = nil
                peekUntil = nil
                reactionUntil = nil
                cues.append(.hideBehindNotch)
            }
        }
        if sleeping && !wasAsleep {
            cues += [.pose(.sleep(frame: 0)), .glow(.fallAsleep)]
            if expanded { cues.append(.collapse) }
            expanded = false
            inside = false
            hoverChanged = nil
            side = nil
            peekUntil = nil
            reactionUntil = nil
            cues.append(.hideBehindNotch)
        } else if wasAsleep && !sleeping {
            cues.append(.pose(idlePose))
        }
        guard !locked else { return cues }
        if let changed = hoverChanged {
            if inside && !expanded && now - changed >= 0.3 {
                expanded = true
                life.attention(.hover, at: now)
                cues.append(.expand)
                hoverChanged = nil
            } else if !inside && expanded && now - changed >= 0.4 {
                expanded = false
                cues.append(.collapse)
                if let side, let until = peekUntil, awakeTime < until { cues.append(.peek(side)) }
                else { cues.append(.hideBehindNotch) }
                hoverChanged = nil
            }
        }
        guard !asleep else { return cues }
        if immediatePeekPending {
            nextPeek = awakeTime
            immediatePeekPending = false
        }
        if let until = reactionUntil, awakeTime >= until {
            reactionUntil = nil
            cues.append(.pose(idlePose))
        }
        if let until = peekUntil, awakeTime >= until {
            side = nil
            peekUntil = nil
            nextPeek = peek.next(now: awakeTime, sad: life.isSad)
            if !expanded { cues.append(.hideBehindNotch) }
        }
        if side == nil && !expanded && awakeTime >= nextPeek {
            cues += reveal()
            peekUntil = awakeTime + peek.duration()
            if life.needs.fullness >= 6 && life.needs.energy >= 6 && life.needs.mood >= 6 {
                playfulPeek = (playfulPeek + 1) % 3
                if playfulPeek != 1 {
                    cues.append(.pose(.play(kind: playfulPeek == 2 ? .tumble : .groom, frame: 0)))
                    return cues
                }
            }
            cues.append(.pose(idlePose))
        }
        return cues
    }

    public func hover(_ inside: Bool, at now: TimeInterval) -> [BrathCue] {
        guard now.isFinite, !locked, inside != self.inside else { return [] }
        self.inside = inside
        hoverChanged = now
        return []
    }

    public func resetPresentation(at now: TimeInterval) -> [BrathCue] {
        guard now.isFinite else { return [] }
        advance(to: now)
        let cues: [BrathCue] = expanded ? [.collapse, .hideBehindNotch] : [.hideBehindNotch]
        expanded = false
        inside = false
        hoverChanged = nil
        side = nil
        peekUntil = nil
        reactionUntil = nil
        nextPeek = peek.next(now: awakeTime, sad: life.isSad)
        started = true
        return cues
    }

    public func screensChanged(at now: TimeInterval) -> [BrathCue] {
        guard now.isFinite else { return [] }
        let cues = resetPresentation(at: now)
        return cues.contains(.collapse) ? [.collapse, .hide] : [.hide]
    }

    public func menuBarCard(_ expanded: Bool, at now: TimeInterval) -> [BrathCue] {
        guard now.isFinite, !locked, expanded != self.expanded else { return [] }
        advance(to: now)
        self.expanded = expanded
        inside = false
        hoverChanged = nil
        if expanded { life.attention(.hover, at: now) }
        return [expanded ? .expand : .collapse]
    }

    private var idlePose: BrathPose { life.isSad ? .sad : .run(frame: 0) }

    private func reveal() -> [BrathCue] {
        side = nextSide
        nextSide = nextSide == .left ? .right : .left
        return [.peek(side!)]
    }

    private func advance(to now: TimeInterval) {
        guard now >= lastTime else { return }
        let elapsed = now - lastTime
        lastTime = now
        if asleep { life.asleep(for: min(120, elapsed)) }
        else { life.awake(for: min(120, elapsed)); awakeTime += elapsed }
    }
}
