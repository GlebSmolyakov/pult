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
    case pose(BrathPose), glow(BrathGlowEvent), hide, show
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

    private var gate = BrathReactionGate()
    private var peek: BrathPeek
    private var lastTime: TimeInterval
    private var activeTime: TimeInterval = 0
    private var nextPeek: TimeInterval?
    private var peekUntil: TimeInterval?
    private var reactionUntil: TimeInterval?
    private var side: BrathSide?
    private var nextSide: BrathSide = .left
    private var locked = false
    private var started = false
    private var inside = false
    private var hideAfterHover: TimeInterval?
    private var immediatePeekPending: Bool
    private var playfulPeek = 0
    private var idlePaused = false
    private var lastEvent: TimeInterval?

    public init(now: TimeInterval, peek: BrathPeek = BrathPeek(), peekImmediately: Bool = false) {
        immediatePeekPending = peekImmediately
        lastTime = now
        var schedule = peek
        nextPeek = schedule.next(now: 0)
        self.peek = schedule
    }

    public func handle(_ event: BrathEvent, at now: TimeInterval) -> [BrathCue] {
        guard event != .quit, now.isFinite else { return [] }
        advance(to: now)
        lastEvent = now
        let resumed = idlePaused
        if resumed {
            idlePaused = false
            nextPeek = peek.next(now: activeTime)
        }
        let reaction = gate.react(to: event, at: now)
        guard reaction != .none, !locked else { return [] }
        if !resumed || inside { nextPeek = nil }
        started = true
        var cues: [BrathCue] = side == nil ? reveal() : []
        let duration: TimeInterval
        switch reaction {
        case .eat: duration = 1.5
        case .squint: duration = 1
        case .hop: duration = 0.6
        case .chew, .none: duration = 0.8
        }
        reactionUntil = activeTime + duration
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
        advance(to: now, paused: self.locked || locked)
        if locked != self.locked {
            self.locked = locked
            cues.append(locked ? .hide : .show)
            if locked { cues += resetPresentation(at: now) }
        }
        guard !locked else { return cues }
        if let until = reactionUntil, activeTime >= until {
            reactionUntil = nil
            cues.append(.pose(.run(frame: 0)))
        }
        let eventIdle = lastEvent.map { max(0, now - $0) } ?? .infinity
        let paused = idleSeconds >= 300 && eventIdle >= 300
        if paused != idlePaused {
            idlePaused = paused
            if paused {
                nextPeek = nil
                immediatePeekPending = false
                peekUntil = nil
                if !inside && hideAfterHover == nil && side != nil {
                    side = nil
                    cues.append(.hideBehindNotch)
                }
            } else {
                nextPeek = peek.next(now: activeTime)
            }
        }
        if let until = hideAfterHover, now >= until {
            hideAfterHover = nil
            if activeTime >= (peekUntil ?? activeTime) {
                peekUntil = nil
                side = nil
                nextPeek = idlePaused ? nil : peek.next(now: activeTime)
                cues.append(.hideBehindNotch)
            }
        }
        guard !idlePaused else { return cues }
        if immediatePeekPending {
            nextPeek = activeTime
            immediatePeekPending = false
        }
        if let until = peekUntil, activeTime >= until {
            peekUntil = nil
            if !inside && hideAfterHover == nil {
                side = nil
                if nextPeek == nil { nextPeek = peek.next(now: activeTime) }
                cues.append(.hideBehindNotch)
            }
        }
        if side == nil, let nextPeek, activeTime >= nextPeek {
            self.nextPeek = nil
            cues += reveal()
            peekUntil = activeTime + peek.duration()
            playfulPeek = (playfulPeek + 1) % 3
            if playfulPeek != 1 {
                cues.append(.pose(.play(kind: playfulPeek == 2 ? .tumble : .groom, frame: 0)))
            } else { cues.append(.pose(.run(frame: 0))) }
        }
        return cues
    }

    public func hover(_ inside: Bool, at now: TimeInterval) -> [BrathCue] {
        guard now.isFinite, !locked, inside != self.inside else { return [] }
        advance(to: now)
        self.inside = inside
        if inside {
            started = true
            hideAfterHover = nil
            nextPeek = nil
            guard side == nil else { return [] }
            return reveal() + [.pose(.run(frame: 0))]
        }
        hideAfterHover = now + 0.4
        return []
    }

    public func resetPresentation(at now: TimeInterval) -> [BrathCue] {
        guard now.isFinite else { return [] }
        advance(to: now)
        inside = false
        hideAfterHover = nil
        side = nil
        peekUntil = nil
        reactionUntil = nil
        nextPeek = idlePaused ? nil : peek.next(now: activeTime)
        started = true
        return [.hideBehindNotch, .pose(.run(frame: 0))]
    }

    public func screensChanged(at now: TimeInterval) -> [BrathCue] {
        guard now.isFinite else { return [] }
        _ = resetPresentation(at: now)
        return [.hide, .pose(.run(frame: 0))]
    }

    private func reveal() -> [BrathCue] {
        side = nextSide
        nextSide = nextSide == .left ? .right : .left
        return [.peek(side!)]
    }

    private func advance(to now: TimeInterval, paused: Bool = false) {
        guard now >= lastTime else { return }
        let elapsed = now - lastTime
        lastTime = now
        if !locked && !paused { activeTime += elapsed }
    }
}
