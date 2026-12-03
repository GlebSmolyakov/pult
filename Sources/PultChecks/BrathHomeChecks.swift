import AppKit
import BrathApp
import BrathArt
import BrathCore

@MainActor
func brathHomeChecks() throws {
    let builtIn = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    let external = CGRect(x: -2560, y: 0, width: 2560, height: 1440)
    let notch = CGRect(x: 771.5, y: 1085, width: 185, height: 32)
    expectEqual(BrathDirector.home(screens: []), .menuBar)
    expectEqual(BrathDirector.home(screens: [(external, nil)]), .menuBar)
    expectEqual(BrathDirector.home(screens: [(builtIn, notch)]), .notch(notch))
    expectEqual(BrathDirector.home(screens: [(external, nil), (builtIn, notch)]), .notch(notch))
    expectEqual(BrathDirector.home(screens: [(builtIn, notch), (external, nil)]), .notch(notch))
    expectEqual(BrathDirector.home(screens: [(external, notch), (builtIn, .zero)]), .menuBar)
    check(BrathPresence.notch(frame: external, left: nil, right: nil) == nil)
    check(BrathPresence.notch(frame: builtIn, left: CGRect(x: 0, y: 1085, width: 771.5, height: 32), right: nil) == nil)

    let director = BrathDirector(life: BrathLife(), now: 0, peek: BrathPeek(random: { 0 }))
    _ = director.tick(now: 0, idleSeconds: 0, locked: false)
    _ = director.hover(true, at: 1)
    check(director.tick(now: 1.31, idleSeconds: 0, locked: false).contains(.expand))
    expectEqual(director.screensChanged(at: 2), [.collapse, .hide])
    expectEqual(BrathDirector.home(screens: [(external, nil)]), .menuBar)
    expectEqual(director.tick(now: 2.5, idleSeconds: 0, locked: false), [])
    expectEqual(director.screensChanged(at: 3), [.hide])
    expectEqual(director.menuBarCard(true, at: 4), [.expand])
    expectEqual(director.menuBarCard(true, at: 4.1), [])
    expectEqual(director.screensChanged(at: 5), [.collapse, .hide])
    expectEqual(BrathDirector.home(screens: [(builtIn, notch), (external, nil)]), .notch(notch))
    expectEqual(director.tick(now: 5.5, idleSeconds: 0, locked: false), [])
    expectEqual(director.menuBarCard(true, at: 6), [.expand])
    expectEqual(director.menuBarCard(false, at: 7), [.collapse])
    expectEqual(director.screensChanged(at: 8), [.hide])
    _ = director.hover(true, at: 9)
    expectEqual(director.screensChanged(at: 9.1), [.hide])
    check(!director.tick(now: 9.5, idleSeconds: 0, locked: false).contains(.expand))
    _ = director.tick(now: 10, idleSeconds: 0, locked: true)
    expectEqual(director.menuBarCard(true, at: 11), [])
    expectEqual(director.screensChanged(at: 12), [.hide])
    check(!director.tick(now: 13, idleSeconds: 0, locked: true).contains(.show))

    for frame in 0..<4 {
        let image = StatusFallback.icon(pose: .run(frame: frame))
        expectEqual(max(image.size.width, image.size.height), 18)
        check(image.size.width > 0 && image.size.height > 0)
        check(!image.isTemplate)
        var rect = CGRect(origin: .zero, size: image.size)
        check(image.cgImage(forProposedRect: &rect, context: nil, hints: nil) != nil)
    }
}
