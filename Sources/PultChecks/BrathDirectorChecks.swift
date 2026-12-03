import Foundation
import AppKit
import BrathCore
import BrathArt
import BrathProtocol
import BrathApp

@MainActor
func brathDirectorChecks() throws {
    let d = BrathDirector(now: 0, peek: BrathPeek(random: { 0 }))
    let start = d.tick(now: 0, idleSeconds: 0, locked: false)
    check(start.contains(.peek(.right)) && start.contains(.pose(.idle(frame: 0))), "С запуска сидит в правом крыле")
    let reaction = BrathDirector(now: 0)
    _ = reaction.tick(now: 0, idleSeconds: 0, locked: false)
    expectEqual(reaction.handle(.snapped, at: 1), [.pose(.squint), .glow(.snap)])
    expectEqual(reaction.handle(.copied, at: 1.1), [])
    expectEqual(reaction.tick(now: 1.999, idleSeconds: 0, locked: false), [])
    expectEqual(reaction.tick(now: 2, idleSeconds: 0, locked: false), [.pose(.idle(frame: 0))])
    expectEqual(d.tick(now: 179.999, idleSeconds: 0, locked: false), [])
    expectEqual(d.tick(now: 180, idleSeconds: 0, locked: false), [.pose(.run(frame: 0))])
    expectEqual(d.tick(now: 184.999, idleSeconds: 0, locked: false), [])
    expectEqual(d.tick(now: 185, idleSeconds: 0, locked: false), [.pose(.idle(frame: 0))])
    expectEqual(d.tick(now: 365, idleSeconds: 0, locked: false), [.pose(.play(kind: .tumble, frame: 0))])
    expectEqual(d.tick(now: 370, idleSeconds: 0, locked: false), [.pose(.idle(frame: 0))])
    expectEqual(d.tick(now: 550, idleSeconds: 0, locked: false), [.pose(.play(kind: .groom, frame: 0))])
    expectEqual(d.tick(now: 555, idleSeconds: 0, locked: false), [.pose(.idle(frame: 0))])
    let high = BrathDirector(now: 0, peek: BrathPeek(random: { 1 }))
    _ = high.tick(now: 0, idleSeconds: 0, locked: false)
    expectEqual(high.tick(now: 359.999, idleSeconds: 0, locked: false), [])
    expectEqual(high.tick(now: 360, idleSeconds: 0, locked: false), [.pose(.run(frame: 0))])
    expectEqual(high.tick(now: 369.999, idleSeconds: 0, locked: false), [])
    expectEqual(high.tick(now: 370, idleSeconds: 0, locked: false), [.pose(.idle(frame: 0))])
    brathSleepChecks()
    brathHoverChecks()
    try brathHomeChecks()
    let animated: [BrathPose] = [.run(frame: 0), .eat(frame: 0), .hop(frame: 0), .play(kind: .tumble, frame: 0), .play(kind: .groom, frame: 0)]
    for pose in animated {
        for tick in 0..<(pose.frameCount * 3) {
            let elapsed = Double(tick) / 10
            expectEqual(NotchWindow.animationPose(pose, elapsed: elapsed, reduceMotion: false), pose.atFrame(tick))
            expectEqual(NotchWindow.animationPose(pose, elapsed: elapsed + 0.099, reduceMotion: false), pose.atFrame(tick))
        }
    }
    let reducedMotion: [(BrathPose, BrathPose)] = [
        (.run(frame: 2), .idle(frame: 0)),
        (.play(kind: .tumble, frame: 2), .idle(frame: 0)),
        (.play(kind: .groom, frame: 2), .idle(frame: 0)),
        (.eat(frame: 2), .eat(frame: 0)),
        (.hop(frame: 2), .hop(frame: 0)),
        (.idle(frame: 1), .idle(frame: 0)),
        (.lie, .lie),
        (.sleep(frame: 1), .sleep(frame: 0)),
        (.squint, .squint),
        (.fallAsleep(frame: 2), .fallAsleep(frame: 0)),
        (.wake(frame: 2), .wake(frame: 0))
    ]
    for (pose, expected) in reducedMotion {
        for elapsed in [0.0, 0.1, 0.5, 1, 4, 100] {
            expectEqual(NotchWindow.animationPose(pose, elapsed: elapsed, reduceMotion: true), expected)
            expectEqual(StatusFallback.animationPose(pose, elapsed: elapsed, reduceMotion: true), expected)
        }
    }
    for (time, frame) in [(0.0, 0), (0.499, 0), (0.5, 1), (0.999, 1), (1, 0)] {
        expectEqual(NotchWindow.animationPose(.sleep(frame: 0), elapsed: time, reduceMotion: false), .sleep(frame: frame))
        expectEqual(StatusFallback.animationPose(.sleep(frame: 0), elapsed: time, reduceMotion: false), .sleep(frame: frame))
    }
    expectEqual(NotchWindow.animationPose(.idle(frame: 0), elapsed: 3.8, reduceMotion: false), .idle(frame: 1))
    expectEqual(NotchWindow.animationPose(.idle(frame: 0), elapsed: 4, reduceMotion: false), .idle(frame: 0))
    for pose in [BrathPose.fallAsleep(frame: 0), .wake(frame: 0)] {
        expectEqual(NotchWindow.animationPose(pose, elapsed: 0.4, reduceMotion: false), pose.atFrame(2))
        expectEqual(NotchWindow.animationPose(pose, elapsed: 0.7, reduceMotion: false), pose.atFrame(2))
    }
    let run = BrathPose.run(frame: 0)
    let runStart = NotchWindow.spriteFrame(run, elapsed: 0, reduceMotion: false, notchWidth: 185, side: .right)
    let runMoved = NotchWindow.spriteFrame(run, elapsed: 0.8, reduceMotion: false, notchWidth: 185, side: .right)
    check(runStart.minX != runMoved.minX, "Пробежка перемещает Brath по крылу")
    expectEqual(NotchWindow.spriteFrame(run, elapsed: 0, reduceMotion: true, notchWidth: 185, side: .right),
                NotchWindow.spriteFrame(run, elapsed: 0.8, reduceMotion: true, notchWidth: 185, side: .right))
    let notch = CGRect(x: 0, y: 0, width: 185, height: 32)
    let shape = BrathGeometry.compactPath(notch: notch)
    for tick in 0..<16 {
        let elapsed = Double(tick) / 10
        let current = NotchWindow.animationPose(run, elapsed: elapsed, reduceMotion: false)
        let pixels = brathSprite(current).pixels
        let ink = pixels.enumerated().reduce(CGRect.null) { bounds, row in
            row.element.enumerated().reduce(bounds) { result, cell in
                cell.element < 0 ? result : result.union(CGRect(x: cell.offset * 2, y: row.offset * 2, width: 2, height: 2))
            }
        }
        let placement = NotchWindow.spriteFrame(run, elapsed: elapsed, reduceMotion: false, notchWidth: notch.width, side: .right)
        let bounds = ink.offsetBy(dx: placement.minX, dy: placement.minY)
        var clearance = bounds.minX - notch.maxX >= 3
        for x in [bounds.minX, bounds.maxX] {
            for y in [bounds.minY, bounds.maxY] {
                for step in 0..<32 {
                    let angle = CGFloat(step) * .pi / 16
                    if !shape.contains(CGPoint(x: x + cos(angle) * 3, y: y + sin(angle) * 3)) { clearance = false }
                }
            }
        }
        check(clearance, "Пробежка сохраняет отступ от формы ≥3 точки")
    }
    check(BrathPanel.overlayLevel.rawValue > NSWindow.Level.mainMenu.rawValue)
    let frame = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    let left = CGRect(x: 0, y: 1085, width: 771.5, height: 32)
    let right = CGRect(x: 956.5, y: 1085, width: 771.5, height: 32)
    expectEqual(BrathPresence.notch(frame: frame, left: nil, right: nil), nil)
    let detectedNotch = try require(BrathPresence.notch(frame: frame, left: left, right: right))
    expectEqual(detectedNotch, CGRect(x: 771.5, y: 1085, width: 185, height: 32))
    expectEqual(NotchWindow.windowFrame(notch: detectedNotch, side: nil), CGRect(x: 771.5, y: 1085, width: 185, height: 32))
    expectEqual(NotchWindow.windowFrame(notch: detectedNotch, side: .left), CGRect(x: 730, y: 1085, width: 226.5, height: 32))
    expectEqual(NotchWindow.windowFrame(notch: detectedNotch, side: .right), CGRect(x: 771.5, y: 1085, width: 226.5, height: 32))
    for side: BrathSide? in [nil, .left, .right] {
        let target = NotchWindow.windowFrame(notch: detectedNotch, side: side)
        expectEqual(target.maxY, frame.maxY)
        expectEqual(target.height, 32)
        check(target.width <= detectedNotch.width + BrathGeometry.wingWidth)
        expectEqual(BrathPanel.unconstrainedFrame(target), target)
    }
    check(BrathGlow(device: nil) == nil, "Без Metal свечение необязательно")
}

@MainActor private func brathSleepChecks() {
    let d = BrathDirector(now: 0)
    _ = d.tick(now: 0, idleSeconds: 0, locked: false)
    expectEqual(d.tick(now: 119.999, idleSeconds: 119.999, locked: false), [])
    expectEqual(d.tick(now: 120, idleSeconds: 120, locked: false), [.pose(.fallAsleep(frame: 0))])
    expectEqual(d.tick(now: 120.5, idleSeconds: 120.5, locked: false), [.pose(.sleep(frame: 0))])
    expectEqual(d.tick(now: 10_000, idleSeconds: 10_000, locked: false), [])
    expectEqual(d.tick(now: 10_001, idleSeconds: 0, locked: false), [.pose(.wake(frame: 0))])
    expectEqual(d.tick(now: 10_001.8, idleSeconds: 0.8, locked: false), [.pose(.idle(frame: 0))])
    for event in [BrathEvent.copied, .snapped, .layoutFixed] {
        let sleeper = BrathDirector(now: 0)
        _ = sleeper.tick(now: 120, idleSeconds: 120, locked: false)
        let cues = sleeper.handle(event, at: 121)
        switch event {
        case .copied: check(cues.contains(.pose(.eat(frame: 0))) && cues.contains(.glow(.eat)))
        case .snapped: check(cues.contains(.pose(.squint)) && cues.contains(.glow(.snap)))
        case .layoutFixed: check(cues.contains(.pose(.hop(frame: 0))))
        case .quit: break
        }
        expectEqual(sleeper.tick(now: 123, idleSeconds: 123, locked: false), [.pose(.idle(frame: 0))])
        expectEqual(sleeper.tick(now: 240.999, idleSeconds: 240.999, locked: false), [])
        expectEqual(sleeper.tick(now: 241, idleSeconds: 241, locked: false), [.pose(.fallAsleep(frame: 0))])
    }
    for invalid in [Double.nan, .infinity, -.infinity, -1] {
        let sleeper = BrathDirector(now: 0)
        _ = sleeper.tick(now: 120, idleSeconds: 120, locked: false)
        expectEqual(sleeper.tick(now: 121, idleSeconds: invalid, locked: false), [.pose(.wake(frame: 0))])
        expectEqual(sleeper.tick(now: 122, idleSeconds: invalid, locked: false), [.pose(.idle(frame: 0))])
        expectEqual(sleeper.tick(now: 123, idleSeconds: invalid, locked: false), [])
    }
    let locked = BrathDirector(now: 0, peek: BrathPeek(random: { 0 }))
    _ = locked.tick(now: 0, idleSeconds: 0, locked: false)
    check(locked.tick(now: 1, idleSeconds: 0, locked: true).contains(.hide))
    expectEqual(locked.handle(.copied, at: 2), [])
    let unlocked = locked.tick(now: 1000, idleSeconds: 0, locked: false)
    check(unlocked.contains(.show) && unlocked.contains(.peek(.right)))
    check(!unlocked.contains(.pose(.run(frame: 0))), "Блокировка не запускает отложенную игру")
    expectEqual(locked.handle(.quit, at: 1001), [])
    expectEqual(locked.tick(now: .nan, idleSeconds: 0, locked: false), [])
    var reads: [(CGEventSourceStateID, CGEventType)] = []
    expectEqual(BrathPresence.idleSeconds(using: { state, event in reads.append((state, event)); return 301 }), 301)
    expectEqual(reads.count, 1)
    expectEqual(reads.first?.0, .combinedSessionState)
    expectEqual(reads.first?.1.rawValue, UInt32.max)
}

@MainActor private func brathHoverChecks() {
    let d = BrathDirector(now: 0)
    _ = d.tick(now: 0, idleSeconds: 0, locked: false)
    expectEqual(d.hover(true, at: 1), [.hideBehindNotch])
    expectEqual(d.tick(now: 10, idleSeconds: 0, locked: false), [])
    _ = d.hover(false, at: 11)
    expectEqual(d.tick(now: 11.399, idleSeconds: 0, locked: false), [])
    expectEqual(d.tick(now: 11.4, idleSeconds: 0, locked: false), [.peek(.right)])
    _ = d.hover(true, at: 12)
    _ = d.hover(false, at: 13)
    expectEqual(d.hover(true, at: 13.399), [])
    expectEqual(d.tick(now: 14, idleSeconds: 0, locked: false), [])
    let event = d.handle(.snapped, at: 15)
    check(!event.contains(.peek(.right)) && !event.contains(.glow(.snap)), "Событие не раскрывает крыло под мышью")
    _ = d.hover(false, at: 16)
    expectEqual(d.tick(now: 16.4, idleSeconds: 0, locked: false), [.peek(.right), .pose(.idle(frame: 0))])
    let notch = CGRect(x: 772, y: 1085, width: 185, height: 32)
    let wing = CGPoint(x: notch.maxX + 20, y: notch.maxY - 16)
    let window = NotchWindow(notch: notch)
    window.apply(.peek(.right), now: 0)
    var hoverNow: TimeInterval = 20
    window.onHover = { inside in
        for cue in d.hover(inside, at: hoverNow) { window.apply(cue, now: hoverNow) }
    }
    window.pollHover(location: wing, now: 20)
    expectEqual(window.frame, NotchWindow.windowFrame(notch: notch, side: nil))
    check(window.ignoresMouseEvents, "Свёрнутое окно сразу пропускает мышь")
    for time in stride(from: 20.25, through: 23, by: 0.25) {
        hoverNow = time
        window.pollHover(location: wing, now: time)
    }
    expectEqual(d.tick(now: 23, idleSeconds: 0, locked: false), [])
    let outside = CGPoint(x: notch.midX, y: notch.midY)
    hoverNow = 23.25
    window.pollHover(location: outside, now: hoverNow)
    expectEqual(d.tick(now: 23.649, idleSeconds: 0, locked: false), [])
    expectEqual(d.tick(now: 23.65, idleSeconds: 0, locked: false), [.peek(.right)])
    window.apply(.peek(.right), now: 23.65)
    hoverNow = 24
    window.pollHover(location: wing, now: hoverNow)
    hoverNow = 24.25
    window.pollHover(location: outside, now: hoverNow)
    hoverNow = 24.65
    window.pollHover(location: wing, now: hoverNow, force: true)
    expectEqual(d.tick(now: 24.65, idleSeconds: 0, locked: false), [])
    check(window.ignoresMouseEvents, "Возврат мыши отменяет появление даже в момент срока")
    check(!NotchWindow.containsWing(location: CGPoint(x: notch.midX, y: notch.midY), notch: notch), "Сам вырез не зона наведения")
    window.close()
}
