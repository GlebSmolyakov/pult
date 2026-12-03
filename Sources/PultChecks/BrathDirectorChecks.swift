import Foundation
import AppKit
import BrathCore
import BrathArt
import BrathProtocol
import BrathApp

@MainActor
func brathDirectorChecks() throws {
    let hover = BrathDirector(now: 0, peek: BrathPeek(random: { 0 }))
    _ = hover.tick(now: 0, idleSeconds: 0, locked: false)
    let entered = hover.hover(true, at: 1)
    check(entered.contains(.peek(.left)), "Наведение сразу показывает только крыло")
    expectEqual(hover.tick(now: 10, idleSeconds: 0, locked: false), [])
    _ = hover.hover(false, at: 11)
    check(!hover.tick(now: 11.39, idleSeconds: 0, locked: false).contains(.hideBehindNotch), "Крыло остаётся на 0,4 с после ухода")
    check(hover.tick(now: 11.41, idleSeconds: 0, locked: false).contains(.hideBehindNotch), "После ухода крыло прячется через 0,4 с")
    brathIdlePauseChecks()
    brathHoverLifetimeChecks()
    try brathHomeChecks()
    let animated: [BrathPose] = [.run(frame: 0), .eat(frame: 0), .hop(frame: 0), .idle(frame: 0), .play(kind: .tumble, frame: 0), .play(kind: .groom, frame: 0)]
    for pose in animated {
        for tick in 0..<(pose.frameCount * 3) {
            let elapsed = Double(tick) / 10
            expectEqual(NotchWindow.animationPose(pose, elapsed: elapsed, reduceMotion: false), pose.atFrame(tick))
            expectEqual(NotchWindow.animationPose(pose, elapsed: elapsed + 0.099, reduceMotion: false), pose.atFrame(tick))
        }
    }
    for pose in animated + [.squint] {
        for elapsed in [0.0, 0.1, 0.5, 1, 4, 100] {
            expectEqual(NotchWindow.animationPose(pose, elapsed: elapsed, reduceMotion: true), pose.atFrame(0))
        }
    }
    expectEqual(NotchWindow.animationPose(.run(frame: 0), elapsed: 3.8, reduceMotion: false), .idle(frame: 1))
    expectEqual(NotchWindow.animationPose(.run(frame: 0), elapsed: 4, reduceMotion: false), .run(frame: 0))
    check(BrathPanel.overlayLevel.rawValue > NSWindow.Level.mainMenu.rawValue)

    let d = BrathDirector(now: 0, peek: BrathPeek(random: { 0 }))
    expectEqual(d.tick(now: 0, idleSeconds: 0, locked: false), [.hideBehindNotch])
    expectEqual(d.handle(.copied, at: 1), [.peek(.left), .pose(.eat(frame: 0)), .glow(.eat)])
    check(d.tick(now: 3, idleSeconds: 0, locked: false).contains(.hideBehindNotch))
    expectEqual(d.handle(.copied, at: 30), [.peek(.right), .pose(.eat(frame: 0))])
    expectEqual(d.handle(.quit, at: 31), [])
    _ = d.tick(now: 32, idleSeconds: 0, locked: false)
    expectEqual(d.tick(now: 212, idleSeconds: 0, locked: false), [.peek(.left), .pose(.run(frame: 0))])
    expectEqual(d.tick(now: 217, idleSeconds: 0, locked: false), [.hideBehindNotch])
    expectEqual(d.tick(now: 397, idleSeconds: 0, locked: false), [.peek(.right), .pose(.play(kind: .tumble, frame: 0))])
    expectEqual(d.tick(now: 402, idleSeconds: 0, locked: false), [.hideBehindNotch])
    expectEqual(d.tick(now: 582, idleSeconds: 0, locked: false), [.peek(.left), .pose(.play(kind: .groom, frame: 0))])
    expectEqual(d.tick(now: 587, idleSeconds: 0, locked: false), [.hideBehindNotch])
    expectEqual(d.tick(now: 10_000, idleSeconds: 0, locked: false), [.peek(.right), .pose(.run(frame: 0))])

    let held = BrathDirector(now: 0, peek: BrathPeek(random: { 0 }))
    _ = held.tick(now: 0, idleSeconds: 0, locked: false)
    expectEqual(held.tick(now: 180, idleSeconds: 0, locked: false), [.peek(.left), .pose(.run(frame: 0))])
    expectEqual(held.hover(true, at: 181), [])
    expectEqual(held.tick(now: 186, idleSeconds: 0, locked: false), [])
    expectEqual(held.tick(now: 1000, idleSeconds: 0, locked: false), [])
    expectEqual(held.handle(.snapped, at: 1001), [.pose(.squint), .glow(.snap)])
    expectEqual(held.tick(now: 1003, idleSeconds: 0, locked: false), [.pose(.run(frame: 0))])
    expectEqual(held.hover(false, at: 1004), [])
    expectEqual(held.tick(now: 1004.39, idleSeconds: 0, locked: false), [])
    expectEqual(held.hover(true, at: 1004.39), [])
    expectEqual(held.tick(now: 1005, idleSeconds: 0, locked: false), [])
    expectEqual(held.hover(false, at: 1006), [])
    expectEqual(held.tick(now: 1006.41, idleSeconds: 0, locked: false), [.hideBehindNotch])
    expectEqual(held.tick(now: 1186.4, idleSeconds: 0, locked: false), [])
    expectEqual(held.tick(now: 1186.42, idleSeconds: 0, locked: false), [.peek(.right), .pose(.play(kind: .tumble, frame: 0))])

    let duringReaction = BrathDirector(now: 0, peek: BrathPeek(random: { 0 }))
    _ = duringReaction.handle(.copied, at: 1)
    expectEqual(duringReaction.hover(true, at: 1.1), [])
    expectEqual(duringReaction.tick(now: 3, idleSeconds: 0, locked: false), [.pose(.run(frame: 0))])
    expectEqual(duringReaction.hover(false, at: 4), [])
    expectEqual(duringReaction.tick(now: 4.41, idleSeconds: 0, locked: false), [.hideBehindNotch])
    _ = duringReaction.hover(true, at: 5)
    _ = duringReaction.hover(false, at: 5.1)
    _ = duringReaction.handle(.layoutFixed, at: 5.2)
    expectEqual(duringReaction.tick(now: 5.51, idleSeconds: 0, locked: false), [])
    expectEqual(duringReaction.tick(now: 5.799, idleSeconds: 0, locked: false), [])
    expectEqual(duringReaction.tick(now: 5.801, idleSeconds: 0, locked: false), [.pose(.run(frame: 0)), .hideBehindNotch])
    expectEqual(duringReaction.tick(now: 5.9, idleSeconds: 0, locked: false), [])

    let reaction = BrathDirector(now: 0)
    _ = reaction.tick(now: 0, idleSeconds: 0, locked: false)
    expectEqual(reaction.handle(.snapped, at: 1), [.peek(.left), .pose(.squint), .glow(.snap)])
    expectEqual(reaction.handle(.copied, at: 1.1), [])
    check(reaction.tick(now: 2.01, idleSeconds: 0, locked: false).contains(.hideBehindNotch))
    expectEqual(reaction.handle(.layoutFixed, at: 4), [.peek(.right), .pose(.hop(frame: 0))])
    check(reaction.tick(now: 4.61, idleSeconds: 0, locked: false).contains(.hideBehindNotch))
    check(reaction.handle(.copied, at: 10).contains(.glow(.eat)))
    check(reaction.tick(now: 11.51, idleSeconds: 0, locked: false).contains(.hideBehindNotch))

    let suppressed = BrathDirector(now: 0, peek: BrathPeek(random: { 0 }))
    _ = suppressed.tick(now: 0, idleSeconds: 0, locked: false)
    _ = suppressed.hover(true, at: 1)
    check(suppressed.tick(now: 2, idleSeconds: 0, locked: true).contains(.hide))
    expectEqual(suppressed.hover(true, at: 3), [])
    for event in [BrathEvent.copied, .snapped, .layoutFixed] {
        expectEqual(suppressed.handle(event, at: 4), [])
    }
    expectEqual(suppressed.tick(now: 50_000, idleSeconds: 0, locked: true), [])
    expectEqual(suppressed.tick(now: 50_001, idleSeconds: 0, locked: false), [.show])
    expectEqual(suppressed.tick(now: 50_180.9, idleSeconds: 0, locked: false), [])
    check(suppressed.tick(now: 50_181, idleSeconds: 0, locked: false).contains(.peek(.right)))
    expectEqual(suppressed.hover(true, at: .nan), [])
    expectEqual(suppressed.tick(now: .infinity, idleSeconds: 0, locked: false), [])
    expectEqual(suppressed.handle(.copied, at: .nan), [])

    let immediate = BrathDirector(now: 0, peekImmediately: true)
    check(immediate.tick(now: 0, idleSeconds: 0, locked: false).contains(.peek(.left)))
    let relocated = BrathDirector(now: 0)
    _ = relocated.handle(.copied, at: 1)
    _ = relocated.hover(true, at: 1)
    expectEqual(relocated.resetPresentation(at: 2), [.hideBehindNotch, .pose(.run(frame: 0))])
    expectEqual(relocated.tick(now: 3, idleSeconds: 0, locked: false), [])
    expectEqual(relocated.handle(.copied, at: 30), [.peek(.right), .pose(.eat(frame: 0))])

    let frame = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    let left = CGRect(x: 0, y: 1085, width: 771.5, height: 32)
    let right = CGRect(x: 956.5, y: 1085, width: 771.5, height: 32)
    expectEqual(BrathPresence.notch(frame: frame, left: nil, right: nil), nil)
    let notch = try require(BrathPresence.notch(frame: frame, left: left, right: right))
    expectEqual(notch, CGRect(x: 771.5, y: 1085, width: 185, height: 32))
    expectEqual(NotchWindow.windowFrame(notch: notch, side: nil), notch)
    expectEqual(NotchWindow.windowFrame(notch: notch, side: .left), CGRect(x: 730, y: 1085, width: 226.5, height: 32))
    expectEqual(NotchWindow.windowFrame(notch: notch, side: .right), CGRect(x: 771.5, y: 1085, width: 226.5, height: 32))
    for side: BrathSide? in [nil, .left, .right] {
        let target = NotchWindow.windowFrame(notch: notch, side: side)
        expectEqual(target.maxY, frame.maxY)
        expectEqual(target.height, 32)
        check(target.width <= notch.width + BrathGeometry.wingWidth)
        expectEqual(BrathPanel.unconstrainedFrame(target), target)
    }
    check(BrathGlow(device: nil) == nil, "Без Metal свечение необязательно")
}

@MainActor
private func brathHoverLifetimeChecks() {
    let reactions: [(BrathEvent, TimeInterval, Bool)] = [(.copied, 1.5, false), (.snapped, 1, false), (.layoutFixed, 0.6, false), (.copied, 0.8, true)]
    for (event, duration, chew) in reactions {
        let director = BrathDirector(now: 0, peek: BrathPeek(random: { 0 }))
        _ = director.tick(now: 0, idleSeconds: 0, locked: false)
        if chew {
            _ = director.handle(.copied, at: 1)
            _ = director.tick(now: 3, idleSeconds: 0, locked: false)
        }
        _ = director.hover(true, at: 9)
        _ = director.handle(event, at: 10)
        _ = director.hover(false, at: 10.1)
        expectEqual(director.tick(now: 10.501, idleSeconds: 0, locked: false), [])
        expectEqual(director.tick(now: 10 + duration - 0.001, idleSeconds: 0, locked: false), [])
        expectEqual(director.tick(now: 10 + duration + 0.001, idleSeconds: 0, locked: false), [.pose(.run(frame: 0)), .hideBehindNotch])
    }

    let lateLeave = BrathDirector(now: 0, peek: BrathPeek(random: { 0 }))
    _ = lateLeave.hover(true, at: 9)
    _ = lateLeave.handle(.layoutFixed, at: 10)
    _ = lateLeave.hover(false, at: 10.5)
    expectEqual(lateLeave.tick(now: 10.601, idleSeconds: 0, locked: false), [.pose(.run(frame: 0))])
    expectEqual(lateLeave.tick(now: 10.899, idleSeconds: 0, locked: false), [])
    expectEqual(lateLeave.tick(now: 10.901, idleSeconds: 0, locked: false), [.hideBehindNotch])

    let idlePeek = BrathDirector(now: 0, peek: BrathPeek(random: { 0 }))
    _ = idlePeek.tick(now: 0, idleSeconds: 0, locked: false)
    _ = idlePeek.tick(now: 180, idleSeconds: 0, locked: false)
    _ = idlePeek.hover(true, at: 181)
    _ = idlePeek.hover(false, at: 182)
    expectEqual(idlePeek.tick(now: 182.401, idleSeconds: 0, locked: false), [])
    expectEqual(idlePeek.tick(now: 184.999, idleSeconds: 0, locked: false), [])
    expectEqual(idlePeek.tick(now: 185, idleSeconds: 0, locked: false), [.hideBehindNotch])
    expectEqual(idlePeek.tick(now: 364.999, idleSeconds: 0, locked: false), [])
    check(idlePeek.tick(now: 365, idleSeconds: 0, locked: false).contains(.peek(.right)))
}

@MainActor
private func brathIdlePauseChecks() {
    let paused = BrathDirector(now: 0, peek: BrathPeek(random: { 0 }))
    _ = paused.tick(now: 0, idleSeconds: 0, locked: false)
    expectEqual(paused.tick(now: 299.999, idleSeconds: 299.999, locked: false), [.peek(.left), .pose(.run(frame: 0))])
    expectEqual(paused.tick(now: 300, idleSeconds: 300, locked: false), [.hideBehindNotch])
    expectEqual(paused.tick(now: 10_000, idleSeconds: 10_000, locked: false), [])
    expectEqual(paused.tick(now: 10_001, idleSeconds: 0, locked: false), [])
    expectEqual(paused.tick(now: 10_180.999, idleSeconds: 179.999, locked: false), [])
    expectEqual(paused.tick(now: 10_181, idleSeconds: 180, locked: false), [.peek(.right), .pose(.play(kind: .tumble, frame: 0))])
    expectEqual(paused.tick(now: 10_186, idleSeconds: 185, locked: false), [.hideBehindNotch])

    for event in [BrathEvent.copied, .snapped, .layoutFixed] {
        let resumed = BrathDirector(now: 0, peek: BrathPeek(random: { 1 }))
        expectEqual(resumed.tick(now: 300, idleSeconds: 300, locked: false), [.hideBehindNotch])
        let cues = resumed.handle(event, at: 1000)
        check(cues.contains(.peek(.left)), "Событие показывает реакцию во время паузы")
        switch event {
        case .copied: check(cues.contains(.pose(.eat(frame: 0))) && cues.contains(.glow(.eat)))
        case .snapped: check(cues.contains(.pose(.squint)) && cues.contains(.glow(.snap)))
        case .layoutFixed: check(cues.contains(.pose(.hop(frame: 0))))
        case .quit: break
        }
        check(resumed.tick(now: 1002, idleSeconds: 1002, locked: false).contains(.hideBehindNotch))
        expectEqual(resumed.tick(now: 1299.999, idleSeconds: 1299.999, locked: false), [])
        expectEqual(resumed.tick(now: 1300, idleSeconds: 1300, locked: false), [])
        expectEqual(resumed.tick(now: 2000, idleSeconds: 2000, locked: false), [])
    }

    let eventWake = BrathDirector(now: 0, peek: BrathPeek(random: { 0 }))
    _ = eventWake.tick(now: 300, idleSeconds: 300, locked: false)
    _ = eventWake.handle(.layoutFixed, at: 1000)
    _ = eventWake.tick(now: 1001, idleSeconds: 1001, locked: false)
    expectEqual(eventWake.tick(now: 1179.999, idleSeconds: 1179.999, locked: false), [])
    check(eventWake.tick(now: 1180, idleSeconds: 1180, locked: false).contains(.peek(.right)), "После события новое выглядывание через 3 минуты")

    let inputWake = BrathDirector(now: 0, peek: BrathPeek(random: { 1 }))
    _ = inputWake.tick(now: 300, idleSeconds: 300, locked: false)
    expectEqual(inputWake.tick(now: 1000, idleSeconds: 0, locked: false), [])
    expectEqual(inputWake.tick(now: 1359.999, idleSeconds: 0, locked: false), [])
    check(inputWake.tick(now: 1360, idleSeconds: 0, locked: false).contains(.peek(.left)), "После ввода верхняя граница нового расписания — 6 минут")

    let held = BrathDirector(now: 0, peek: BrathPeek(random: { 0 }))
    _ = held.tick(now: 0, idleSeconds: 0, locked: false)
    _ = held.hover(true, at: 1)
    expectEqual(held.tick(now: 301, idleSeconds: 300, locked: false), [])
    expectEqual(held.tick(now: 1000, idleSeconds: 999, locked: false), [])
    _ = held.hover(false, at: 1000)
    expectEqual(held.tick(now: 1000.39, idleSeconds: 999.39, locked: false), [])
    expectEqual(held.tick(now: 1000.41, idleSeconds: 999.41, locked: false), [.hideBehindNotch])
    expectEqual(held.tick(now: 2000, idleSeconds: 1999, locked: false), [])

    let resumedHover = BrathDirector(now: 0, peek: BrathPeek(random: { 0 }))
    _ = resumedHover.tick(now: 300, idleSeconds: 300, locked: false)
    _ = resumedHover.handle(.layoutFixed, at: 1000)
    _ = resumedHover.hover(true, at: 1000.1)
    expectEqual(resumedHover.tick(now: 1200, idleSeconds: 0, locked: false), [.pose(.run(frame: 0))])
    _ = resumedHover.hover(false, at: 1200)
    expectEqual(resumedHover.tick(now: 1200.39, idleSeconds: 0, locked: false), [])
    expectEqual(resumedHover.tick(now: 1200.41, idleSeconds: 0, locked: false), [.hideBehindNotch])
    expectEqual(resumedHover.tick(now: 1380.4, idleSeconds: 0, locked: false), [])
    check(resumedHover.tick(now: 1380.42, idleSeconds: 0, locked: false).contains(.peek(.right)))

    var reads: [(CGEventSourceStateID, CGEventType)] = []
    expectEqual(BrathPresence.idleSeconds(using: { state, event in
        reads.append((state, event))
        return 301
    }), 301)
    expectEqual(reads.count, 1)
    expectEqual(reads.first?.0, .combinedSessionState)
    expectEqual(reads.first?.1.rawValue, UInt32.max)
}
