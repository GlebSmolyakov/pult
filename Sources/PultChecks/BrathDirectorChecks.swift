import Foundation
import AppKit
import BrathCore
import BrathArt
import BrathProtocol
import BrathApp

@MainActor
func brathDirectorChecks() throws {
    try brathHomeChecks()
    let animated: [BrathPose] = [.run(frame: 0), .eat(frame: 0), .hop(frame: 0), .idle(frame: 0), .play(kind: .tumble, frame: 0), .play(kind: .groom, frame: 0)]
    for pose in animated {
        for tick in 0..<(pose.frameCount * 3) {
            let elapsed = Double(tick) / 10
            expectEqual(NotchWindow.animationPose(pose, elapsed: elapsed, reduceMotion: false), pose.atFrame(tick))
            expectEqual(NotchWindow.animationPose(pose, elapsed: elapsed + 0.099, reduceMotion: false), pose.atFrame(tick))
        }
    }
    for pose in animated + [.sleep(frame: 1), .fallAsleep(frame: 1), .squint, .sad, .portrait] {
        for elapsed in [0.0, 0.1, 0.5, 1, 4, 100] {
            expectEqual(NotchWindow.animationPose(pose, elapsed: elapsed, reduceMotion: true), pose.atFrame(0))
        }
    }
    expectEqual(NotchWindow.animationPose(.run(frame: 0), elapsed: 3.8, reduceMotion: false), .idle(frame: 1))
    expectEqual(NotchWindow.animationPose(.run(frame: 0), elapsed: 4, reduceMotion: false), .run(frame: 0))
    for (elapsed, pose): (Double, BrathPose) in [(0, .fallAsleep(frame: 0)), (0.499, .fallAsleep(frame: 0)), (0.5, .fallAsleep(frame: 1)), (0.999, .fallAsleep(frame: 1)), (1, .sleep(frame: 0)), (1.499, .sleep(frame: 0)), (1.5, .sleep(frame: 1)), (2, .sleep(frame: 0)), (2.5, .sleep(frame: 1))] {
        expectEqual(NotchWindow.animationPose(.sleep(frame: 0), elapsed: elapsed, reduceMotion: false), pose)
    }
    for elapsed in [-1.0, .nan, .infinity] {
        expectEqual(NotchWindow.animationPose(.eat(frame: 0), elapsed: elapsed, reduceMotion: false), .eat(frame: 0))
    }
    let playing = BrathDirector(life: BrathLife(needs: BrathNeeds(fullness: 6, energy: 6, mood: 6)), now: 0, peek: BrathPeek(random: { 0 }))
    _ = playing.tick(now: 0, idleSeconds: 0, locked: false)
    for (index, now) in [180.0, 365, 550, 735].enumerated() {
        let expected: BrathPose = index == 1 ? .play(kind: .tumble, frame: 0) : (index == 2 ? .play(kind: .groom, frame: 0) : .run(frame: 0))
        check(playing.tick(now: now, idleSeconds: 0, locked: false).contains(.pose(expected)), "При высоких шкалах бег чередуется с двумя играми")
        check(playing.tick(now: now + 5, idleSeconds: 0, locked: false).contains(.hideBehindNotch))
    }
    for needs in [BrathNeeds(fullness: 5), BrathNeeds(energy: 5), BrathNeeds(mood: 5)] {
        let calm = BrathDirector(life: BrathLife(needs: needs), now: 0, peek: BrathPeek(random: { 0 }))
        _ = calm.tick(now: 0, idleSeconds: 0, locked: false)
        for now in [180.0, 365, 550] {
            check(calm.tick(now: now, idleSeconds: 0, locked: false).contains(.pose(.run(frame: 0))), "Любая шкала ниже 6 запрещает игру")
            _ = calm.tick(now: now + 5, idleSeconds: 0, locked: false)
        }
    }
    let interrupted = BrathDirector(life: BrathLife(), now: 0, peek: BrathPeek(random: { 0 }))
    _ = interrupted.tick(now: 0, idleSeconds: 0, locked: false)
    _ = interrupted.tick(now: 180, idleSeconds: 0, locked: false)
    _ = interrupted.tick(now: 185, idleSeconds: 0, locked: false)
    check(interrupted.tick(now: 365, idleSeconds: 0, locked: false).contains(.pose(.play(kind: .tumble, frame: 0))))
    check(interrupted.handle(.snapped, at: 365.1).contains(.pose(.squint)), "Событие прерывает игру")
    check(interrupted.tick(now: 366.2, idleSeconds: 0, locked: false).contains(.hideBehindNotch))
    let measuredIdle = BrathPresence.idleSeconds { state, event in
        expectEqual(state, .combinedSessionState)
        expectEqual(event.rawValue, UInt32.max)
        return 2
    }
    expectEqual(measuredIdle, 2)
    let immediate = BrathDirector(life: BrathLife(), now: 1000, peek: BrathPeek(random: { 0 }), peekImmediately: true)
    expectEqual(immediate.tick(now: 1000, idleSeconds: 0, locked: false), [.hideBehindNotch, .peek(.left), .pose(.run(frame: 0))])
    check(!immediate.tick(now: 1001, idleSeconds: 0, locked: false).contains(.hideBehindNotch))
    check(immediate.tick(now: 1005, idleSeconds: 0, locked: false).contains(.hideBehindNotch))
    let relocatedPreview = BrathDirector(life: BrathLife(), now: 1000, peekImmediately: true)
    _ = relocatedPreview.resetPresentation(at: 1000)
    check(relocatedPreview.tick(now: 1000, idleSeconds: 0, locked: false).contains(.peek(.left)))
    let lockedPreview = BrathDirector(life: BrathLife(), now: 1000, peekImmediately: true)
    check(!lockedPreview.tick(now: 1000, idleSeconds: 0, locked: true).contains(.peek(.left)))
    check(lockedPreview.tick(now: 1001, idleSeconds: 0, locked: false).contains(.peek(.left)))
    let ordinary = BrathDirector(life: BrathLife(), now: 1000)
    expectEqual(ordinary.tick(now: 1000, idleSeconds: 0, locked: false), [.hideBehindNotch])
    for event in [BrathEvent.copied, .snapped, .layoutFixed] {
        let waking = BrathDirector(life: BrathLife(), now: 1000, peek: BrathPeek(random: { 0 }))
        _ = waking.tick(now: 1000, idleSeconds: 1040, locked: false)
        check(waking.asleep)
        let cues = waking.handle(event, at: 1001)
        check(!waking.asleep)
        check(cues.contains(.pose(.run(frame: 0))))
        check(cues.contains(.peek(.left)))
        switch event {
        case .copied:
            check(cues.contains(.pose(.eat(frame: 0))))
            check(cues.contains(.glow(.eat)))
        case .snapped:
            check(cues.contains(.pose(.squint)))
            check(cues.contains(.glow(.snap)))
        case .layoutFixed: check(cues.contains(.pose(.hop(frame: 0))))
        case .quit: break
        }
        check(!waking.tick(now: 1001.1, idleSeconds: 1041.1, locked: false).contains(.pose(.sleep(frame: 0))))
        check(!waking.asleep)
        _ = waking.tick(now: 1300.99, idleSeconds: 1340.99, locked: false)
        check(!waking.asleep)
        let sleepingAgain = waking.tick(now: 1301, idleSeconds: 1341, locked: false)
        check(waking.asleep)
        check(sleepingAgain.contains(.pose(.sleep(frame: 0))))
        check(sleepingAgain.contains(.glow(.fallAsleep)))
    }
    let active = BrathDirector(life: BrathLife(), now: 0)
    _ = active.tick(now: 0, idleSeconds: 1040, locked: false)
    _ = active.handle(.snapped, at: 1)
    expectEqual(active.handle(.copied, at: 2), [])
    _ = active.tick(now: 301, idleSeconds: 1341, locked: false)
    check(!active.asleep)
    _ = active.handle(.layoutFixed, at: 301)
    _ = active.resetPresentation(at: 302)
    _ = active.tick(now: 600.99, idleSeconds: 1640.99, locked: false)
    check(!active.asleep)
    _ = active.tick(now: 601, idleSeconds: 1641, locked: false)
    check(active.asleep)
    let hardwareActive = BrathDirector(life: BrathLife(), now: 0)
    _ = hardwareActive.handle(.copied, at: 0)
    _ = hardwareActive.tick(now: 300, idleSeconds: 2, locked: false)
    check(!hardwareActive.asleep)
    let quitSleeping = BrathDirector(life: BrathLife(), now: 0)
    _ = quitSleeping.tick(now: 0, idleSeconds: 1040, locked: false)
    expectEqual(quitSleeping.handle(.quit, at: 1), [])
    check(quitSleeping.asleep)
    for event in [BrathEvent.copied, .snapped, .layoutFixed] {
        let locked = BrathDirector(life: BrathLife(), now: 0)
        _ = locked.tick(now: 0, idleSeconds: 1040, locked: true)
        expectEqual(locked.handle(event, at: 1), [])
        check(locked.asleep)
        check(!locked.tick(now: 2, idleSeconds: 1042, locked: true).contains(.show))
    }
    check(BrathPanel.overlayLevel.rawValue > NSWindow.Level.mainMenu.rawValue)
    var low = BrathPeek(random: { 0 })
    var high = BrathPeek(random: { 0.999 })
    expectEqual(low.next(now: 0, sad: false), 180)
    expectEqual(low.next(now: 20, sad: true), 500)
    check((359..<360).contains(high.next(now: 0, sad: false)))
    check((719..<720).contains(high.next(now: 0, sad: true)))
    expectEqual(low.duration(), 5)
    check((9.99...10).contains(high.duration()))
    var restored = try JSONDecoder().decode(BrathPeek.self, from: JSONEncoder().encode(low))
    check((180...360).contains(restored.next(now: 0, sad: false)))

    let d = BrathDirector(life: BrathLife(), now: 0, peek: BrathPeek(random: { 0 }))
    expectEqual(d.tick(now: 0, idleSeconds: 0, locked: false), [.hideBehindNotch])
    expectEqual(d.handle(.copied, at: 1), [.peek(.left), .pose(.eat(frame: 0)), .glow(.eat)])
    check(d.tick(now: 3, idleSeconds: 0, locked: false).contains(.hideBehindNotch))
    expectEqual(d.handle(.copied, at: 30), [.peek(.right), .pose(.eat(frame: 0))])
    expectEqual(d.handle(.quit, at: 31), [])
    check(d.tick(now: 400, idleSeconds: 301, locked: false).contains(.glow(.fallAsleep)))
    check(!d.tick(now: 460, idleSeconds: 361, locked: false).contains(.glow(.fallAsleep)))
    check(d.handle(.copied, at: 470).contains(.peek(.left)))
    expectEqual(d.hover(true, at: 500), [])
    check(d.tick(now: 500.29, idleSeconds: 0, locked: false).allSatisfy { $0 != .expand })
    check(d.tick(now: 500.31, idleSeconds: 0, locked: false).contains(.expand))
    expectEqual(d.hover(false, at: 501), [])
    check(!d.tick(now: 501.39, idleSeconds: 0, locked: false).contains(.collapse))
    check(d.tick(now: 501.41, idleSeconds: 0, locked: false).contains(.collapse))
    check(d.tick(now: 700, idleSeconds: 0, locked: true).contains(.hide))
    check(!d.tick(now: 701, idleSeconds: 0, locked: true).contains(.hide))
    let before = d.life.needs
    check(d.tick(now: 50_000, idleSeconds: 0, locked: false).contains(.show))
    check(before.fullness - d.life.needs.fullness <= 1)

    let p = BrathDirector(life: BrathLife(), now: 0, peek: BrathPeek(random: { 0 }))
    _ = p.tick(now: 0, idleSeconds: 0, locked: false)
    expectEqual(p.tick(now: 180, idleSeconds: 0, locked: false), [.peek(.left), .pose(.run(frame: 0))])
    _ = p.hover(true, at: 181)
    check(p.tick(now: 181.31, idleSeconds: 0, locked: false).contains(.expand))
    _ = p.hover(false, at: 182)
    _ = p.tick(now: 182.41, idleSeconds: 0, locked: false)
    check(p.tick(now: 186, idleSeconds: 0, locked: false).contains(.hideBehindNotch))
    _ = p.tick(now: 306, idleSeconds: 0, locked: false)
    check(p.tick(now: 366, idleSeconds: 0, locked: false).contains(.peek(.right)))

    let sleeping = BrathDirector(life: BrathLife(), now: 0, peek: BrathPeek(random: { 0 }))
    _ = sleeping.tick(now: 0, idleSeconds: 301, locked: false)
    for now in stride(from: 60.0, through: 3600, by: 60) {
        check(!sleeping.tick(now: now, idleSeconds: 301, locked: false).contains { if case .peek = $0 { return true }; return false })
    }
    expectEqual(sleeping.life.needs.fullness, 8)
    let beforeWake = sleeping.life.needs
    check(!sleeping.tick(now: 3601, idleSeconds: 0, locked: false).contains { if case .peek = $0 { return true }; return false })
    expectEqual(sleeping.life.needs.fullness, beforeWake.fullness)
    expectEqual(sleeping.life.needs.mood, beforeWake.mood)
    let sleepCard = BrathDirector(life: BrathLife(), now: 0)
    _ = sleepCard.tick(now: 0, idleSeconds: 301, locked: false)
    _ = sleepCard.hover(true, at: 1)
    check(sleepCard.tick(now: 1.31, idleSeconds: 302, locked: false).contains(.expand))
    let lockCard = sleepCard.tick(now: 2, idleSeconds: 303, locked: true)
    check(lockCard.contains(.collapse) && lockCard.contains(.hide))
    check(sleepCard.tick(now: 3, idleSeconds: 304, locked: false).contains(.show))
    check(!sleepCard.tick(now: 4, idleSeconds: 305, locked: false).contains(.expand))

    let reaction = BrathDirector(life: BrathLife(needs: BrathNeeds(fullness: 4, energy: 8, mood: 5)), now: 0)
    _ = reaction.tick(now: 0, idleSeconds: 0, locked: false)
    check(reaction.handle(.snapped, at: 1).contains(.pose(.squint)))
    let fullness = reaction.life.needs.fullness
    expectEqual(reaction.handle(.copied, at: 1.1), [])
    expectEqual(reaction.life.needs.fullness, fullness)
    check(reaction.tick(now: 2.01, idleSeconds: 0, locked: false).contains(.hideBehindNotch))
    expectEqual(reaction.handle(.layoutFixed, at: 4), [.peek(.right), .pose(.hop(frame: 0))])
    check(reaction.tick(now: 4.61, idleSeconds: 0, locked: false).contains(.hideBehindNotch))
    check(reaction.handle(.copied, at: 10).contains(.glow(.eat)))
    check(reaction.tick(now: 11.51, idleSeconds: 0, locked: false).contains(.hideBehindNotch))
    let cancelled = BrathDirector(life: BrathLife(), now: 0)
    _ = cancelled.hover(true, at: 0)
    _ = cancelled.hover(false, at: 0.2)
    check(!cancelled.tick(now: 1, idleSeconds: 0, locked: false).contains(.expand))
    let relocated = BrathDirector(life: BrathLife(), now: 0)
    _ = relocated.handle(.copied, at: 1)
    _ = relocated.hover(true, at: 1)
    check(relocated.tick(now: 1.31, idleSeconds: 0, locked: false).contains(.expand))
    expectEqual(relocated.resetPresentation(at: 2), [.collapse, .hideBehindNotch])
    check(!relocated.tick(now: 3, idleSeconds: 0, locked: false).contains(.expand))
    expectEqual(relocated.handle(.copied, at: 30), [.peek(.right), .pose(.eat(frame: 0))])

    let frame = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    let left = CGRect(x: 0, y: 1085, width: 771.5, height: 32)
    let right = CGRect(x: 956.5, y: 1085, width: 771.5, height: 32)
    expectEqual(BrathPresence.notch(frame: frame, left: nil, right: nil), nil)
    let notch = try require(BrathPresence.notch(frame: frame, left: left, right: right))
    expectEqual(notch, CGRect(x: 771.5, y: 1085, width: 185, height: 32))
    expectEqual(NotchWindow.windowFrame(notch: notch, side: nil, expanded: false), notch)
    expectEqual(NotchWindow.windowFrame(notch: notch, side: .left, expanded: false), CGRect(x: 730, y: 1085, width: 226.5, height: 32))
    expectEqual(NotchWindow.windowFrame(notch: notch, side: .right, expanded: false), CGRect(x: 771.5, y: 1085, width: 226.5, height: 32))
    expectEqual(NotchWindow.windowFrame(notch: notch, side: nil, expanded: true), CGRect(x: 674, y: 929, width: 380, height: 188))
    for side: BrathSide? in [nil, .left, .right] {
        for expanded in [false, true] {
            let target = NotchWindow.windowFrame(notch: notch, side: side, expanded: expanded)
            expectEqual(target.maxY, frame.maxY)
            expectEqual(BrathPanel.unconstrainedFrame(target), target)
        }
    }
    check(BrathGlow(device: nil) == nil, "Без Metal свечение необязательно")
}
