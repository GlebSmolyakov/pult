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
    private var schedule: BrathPeek
    private var lastTime: TimeInterval
    private var activeTime: TimeInterval = 0
    private var nextPlay: TimeInterval
    private var actionUntil: TimeInterval?
    private var pose: BrathPose = .idle(frame: 0)
    private var sleeping = false
    private var lastEvent: TimeInterval?
    private var locked = false
    private var started = false
    private var inside = false
    private var returnAfterHover: TimeInterval?
    private var playfulGame = 0

    public init(now: TimeInterval, peek: BrathPeek = BrathPeek(), peekImmediately: Bool = false) {
        lastTime = now.isFinite ? now : 0
        var schedule = peek
        nextPlay = peekImmediately ? 0 : schedule.next(now: 0)
        self.schedule = schedule
    }

    public var hoverReturnDeadline: TimeInterval? { returnAfterHover }

    private var hiddenByHover: Bool { inside || returnAfterHover != nil }

    public func handle(_ event: BrathEvent, at now: TimeInterval) -> [BrathCue] {
        guard event != .quit, now.isFinite, !locked else { return [] }
        advance(to: now)
        lastEvent = now
        let reaction = gate.react(to: event, at: now)
        guard reaction != .none else { return [] }
        sleeping = false
        var cues = presentIfNeeded()
        let duration: TimeInterval
        switch reaction {
        case .eat: duration = 1.5
        case .squint: duration = 1
        case .hop: duration = 0.6
        case .chew, .none: duration = 0.8
        }
        actionUntil = activeTime + duration
        nextPlay = schedule.next(now: actionUntil!)
        switch reaction {
        case .eat(let glow):
            pose = .eat(frame: 0)
            cues.append(.pose(pose))
            if glow && !hiddenByHover { cues.append(.glow(.eat)) }
        case .chew: pose = .eat(frame: 0); cues.append(.pose(pose))
        case .squint:
            pose = .squint
            cues.append(.pose(pose))
            if !hiddenByHover { cues.append(.glow(.snap)) }
        case .hop: pose = .hop(frame: 0); cues.append(.pose(pose))
        case .none: break
        }
        return cues
    }

    public func tick(now: TimeInterval, idleSeconds: TimeInterval, locked: Bool) -> [BrathCue] {
        guard now.isFinite else { return [] }
        advance(to: now, paused: self.locked || locked)
        var cues: [BrathCue] = []
        if locked != self.locked {
            self.locked = locked
            if locked {
                inside = false
                returnAfterHover = nil
                actionUntil = nil
                pose = sleeping ? .sleep(frame: 0) : .idle(frame: 0)
                nextPlay = schedule.next(now: activeTime)
                started = false
                return [.hide]
            }
        }
        guard !locked else { return [] }
        cues += presentIfNeeded()
        if let until = returnAfterHover, now >= until {
            returnAfterHover = nil
            cues.append(.peek(.right))
        }
        let inputIdle = idleSeconds.isFinite && idleSeconds >= 0 ? idleSeconds : 0
        let eventIdle = lastEvent.map { max(0, now - $0) } ?? .infinity
        let shouldSleep = min(inputIdle, eventIdle) >= 120
        if shouldSleep && !sleeping {
            sleeping = true
            pose = .fallAsleep(frame: 0)
            actionUntil = activeTime + 0.5
            cues.append(.pose(pose))
        } else if !shouldSleep && sleeping {
            sleeping = false
            pose = .wake(frame: 0)
            actionUntil = activeTime + 0.8
            nextPlay = schedule.next(now: activeTime)
            cues.append(.pose(pose))
        } else if let until = actionUntil, activeTime >= until {
            actionUntil = nil
            pose = sleeping ? .sleep(frame: 0) : .idle(frame: 0)
            if !sleeping { nextPlay = schedule.next(now: activeTime) }
            cues.append(.pose(pose))
        }
        if !sleeping && actionUntil == nil && activeTime >= nextPlay {
            switch playfulGame % 3 {
            case 0: pose = .run(frame: 0)
            case 1: pose = .play(kind: .tumble, frame: 0)
            default: pose = .play(kind: .groom, frame: 0)
            }
            playfulGame += 1
            actionUntil = activeTime + schedule.duration()
            cues.append(.pose(pose))
        }
        return cues
    }

    public func hover(_ inside: Bool, at now: TimeInterval) -> [BrathCue] {
        guard now.isFinite, !locked, inside != self.inside else { return [] }
        advance(to: now)
        let wasHidden = hiddenByHover
        self.inside = inside
        if inside {
            returnAfterHover = nil
            return wasHidden ? [] : [.hideBehindNotch]
        }
        returnAfterHover = now + 0.4
        return []
    }

    public func resetPresentation(at now: TimeInterval) -> [BrathCue] {
        guard now.isFinite else { return [] }
        advance(to: now)
        inside = false
        returnAfterHover = nil
        started = false
        return locked ? [.hide] : presentIfNeeded()
    }

    public func screensChanged(at now: TimeInterval) -> [BrathCue] {
        guard now.isFinite else { return [] }
        advance(to: now)
        inside = false
        returnAfterHover = nil
        started = false
        return [.hide]
    }

    private func presentIfNeeded() -> [BrathCue] {
        guard !started else { return [] }
        started = true
        return [.show, hiddenByHover ? .hideBehindNotch : .peek(.right), .pose(pose)]
    }

    private func advance(to now: TimeInterval, paused: Bool = false) {
        guard now >= lastTime else { return }
        let elapsed = now - lastTime
        lastTime = now
        if !locked && !paused { activeTime += elapsed }
    }
}
