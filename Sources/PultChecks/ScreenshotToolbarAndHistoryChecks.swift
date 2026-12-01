import AppKit
import Carbon.HIToolbox
import ScreenshotModule
import PultCore

@MainActor func screenshotToolbarAndHistoryChecks(image: CGImage) throws {
    for theme: NSAppearance.Name in [.aqua, .darkAqua] {
        let appearance = try require(NSAppearance(named: theme))
        let icon = ScreenshotIcons.blur()
        check(icon.isTemplate)
        expectEqual(icon.size, CGSize(width: 18, height: 18))
        let rep = try require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 36, pixelsHigh: 36, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = icon.size
        let context = try require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        appearance.performAsCurrentDrawingAppearance { icon.draw(in: CGRect(origin: .zero, size: icon.size)) }
        NSGraphicsContext.restoreGraphicsState()
        var opaque = 0, soft = 0, letter = 0, circle = 0
        for y in 0..<36 {
            for x in 0..<36 {
                let alpha = try require(rep.colorAt(x: x, y: y)).alphaComponent
                if alpha > 0.9 { opaque += 1 }
                if alpha > 0.05 && alpha < 0.9 { soft += 1 }
                if x < 15 && alpha > 0.5 { letter += 1 }
                if x > 22 && alpha > 0.05 { circle += 1 }
            }
        }
        check(opaque > 40 && soft > 40 && letter > 20 && circle > 20, "blur template contains a letter and soft circle in both appearances")
        let small = try require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        small.size = CGSize(width: 16, height: 16)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = try require(NSGraphicsContext(bitmapImageRep: small))
        appearance.performAsCurrentDrawingAppearance { icon.draw(in: CGRect(x: 0, y: 0, width: 16, height: 16)) }
        NSGraphicsContext.restoreGraphicsState()
        var core: [CGFloat] = []
        for y in 21...23 {
            for x in 21...23 { core.append(try require(small.colorAt(x: x, y: y)).alphaComponent) }
        }
        check(try require(core.min()) > 0.3 && require(core.max()) < 0.8, "blur center is a translucent matte spot at sixteen points")
        check(try require(core.max()) - require(core.min()) < 0.12, "blur center is smooth without dots or checkerboard")
    }

    let scope = ShotCaptureScope(overlayWindowIDs: [901, 902])
    check(scope.excludes(windowID: 901))
    check(!scope.excludes(windowID: 301), "own history window remains in capture")
    check(!scope.excludes(windowID: 302), "own context menu remains in capture")
    check(!ShotCaptureScope().excludes(windowID: 301))
    check(HotkeyCenter.eventTarget == GetEventDispatcherTarget(), "hotkeys go to the dispatcher before focused windows and menu tracking")
    let hotkeys = HotkeyCenter(register: { _ in true }, unregister: { _ in })
    let shotCombo = KeyCombo(keyCode: 22, carbonModifiers: UInt32(cmdKey | shiftKey))
    let historyCombo = KeyCombo(keyCode: 8, carbonModifiers: UInt32(cmdKey | shiftKey))
    var historyOpen = false, shots = 0
    check(hotkeys.register(id: "history", combo: historyCombo) { historyOpen.toggle() })
    check(hotkeys.register(id: "screenshot", combo: shotCombo) { if historyOpen { shots += 1 } })
    check(hotkeys.dispatch(combo: historyCombo))
    check(hotkeys.dispatch(combo: shotCombo))
    expectEqual(shots, 1); check(historyOpen)
    hotkeys.unregister(id: "screenshot")
    check(!hotkeys.dispatch(combo: shotCombo)); expectEqual(shots, 1)

    let notifications = NotificationCenter()
    var events: [String] = []
    let names = ["local.pult.screenshotWillBegin", "local.pult.screenshotDidEnd", "local.pult.openSettings"]
    let observers = names.map { name in
        notifications.addObserver(forName: Notification.Name(name), object: nil, queue: nil) { _ in events.append(name) }
    }
    defer { observers.forEach(notifications.removeObserver) }
    var writes = 0, copied = false, succeeds = true
    let session = ShotSession(prepare: { Data([1]) }, copy: { _, transient in
        check(!transient)
        writes += 1; events.append("copy"); copied = succeeds; return succeeds
    }, changeCount: { writes }, contains: { _ in copied }, notifications: notifications)
    session.onClose = { _ in events.append("close") }
    let captureID = session.startCapture()
    expectEqual(session.startCapture(), captureID)
    check(session.completeCapture(captureID))
    session.begin(); session.selected()
    let editor = ShotEditorView(image: image, size: CGSize(width: 720, height: 300), scale: 1, state: ShotState(selection: CGRect(x: 50, y: 150, width: 620, height: 100)))
    editor.onFinish = { _ = session.finish(reason: $0) }
    let toolbar = try require(editor.subviews.first)
    let buttons = toolbar.subviews.compactMap { $0 as? NSButton }
    let gear = try require(buttons.first { $0.toolTip == "Настройки" })
    check(gear.image != nil)
    let blur = try require(buttons.first { $0.toolTip == "Размытие — скрыть текст" })
    check(try require(blur.image).isTemplate)
    let tools = buttons.filter { ShotTool.allCases.map(\.title).contains($0.title) }
    expectEqual(tools.map(\.title), [ShotTool.crop, .rectangle, .arrow, .text, .blur, .marker, .pencil, .number].map(\.title))
    let copyButton = try require(buttons.first { $0.title == "Скопировать ⌃C" })
    let saveButton = try require(buttons.first { $0.title == "Сохранить ⌃S" })
    expectEqual(toolbar.bounds.size.height, 96)
    check(!toolbar.subviews.contains { $0 is NSTextField }, "copy action replaces the hint row")
    for (index, control) in toolbar.subviews.enumerated() {
        check(toolbar.bounds.insetBy(dx: 8, dy: 8).contains(control.frame), "toolbar controls stay inside eight point margins")
        check([CGFloat(24), 72].contains(control.frame.midY), "toolbar has two rows")
        for other in toolbar.subviews.dropFirst(index + 1) { check(!control.frame.intersects(other.frame), "toolbar controls never overlap") }
    }
    for button in tools {
        check(button.frame.width >= 32 && button.frame.height >= 32)
        check(!(button.toolTip ?? "").isEmpty)
    }
    expectEqual(tools.filter { $0.state == .on }.map(\.tag), [ShotTool.crop.rawValue])
    blur.performClick(nil)
    expectEqual(editor.tool, .blur)
    expectEqual(tools.filter { $0.state == .on }.map(\.tag), [ShotTool.blur.rawValue])
    let colors = buttons.filter { $0.action == NSSelectorFromString("chooseColor:") }
    expectEqual(colors.count, 6)
    for color in colors { expectEqual(color.frame.size, CGSize(width: 32, height: 32)) }
    let widths = try require(toolbar.subviews.compactMap { $0 as? NSSegmentedControl }.first)
    check(widths.frame.minX - (colors.last?.frame.maxX ?? 0) >= 12)
    check(saveButton.frame.minX - widths.frame.maxX >= 12)
    expectEqual(copyButton.frame.height, 26)
    expectEqual(copyButton.font, NSFont.systemFont(ofSize: 13))
    for theme: NSAppearance.Name in [.aqua, .darkAqua] {
        let appearance = try require(NSAppearance(named: theme))
        appearance.performAsCurrentDrawingAppearance {
            let light = ShotToolbarStyle.luminance(ShotToolbarStyle.thicknessForeground)
            let dark = ShotToolbarStyle.luminance(ShotToolbarStyle.thicknessBackground)
            let contrast = (max(light, dark) + 0.05) / (min(light, dark) + 0.05)
            check(contrast >= 4.5, "selected thickness text meets WCAG contrast in both themes")
        }
        editor.appearance = appearance
        for button in [tools[0]] + colors {
            check(!button.isBordered)
            let idleRep = try require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = try require(NSGraphicsContext(bitmapImageRep: idleRep))
            appearance.performAsCurrentDrawingAppearance { button.draw(button.bounds) }
            NSGraphicsContext.restoreGraphicsState()
            check(try require(idleRep.colorAt(x: 3, y: 16)).alphaComponent < 0.01, "idle tools and swatches have no permanent tile")
        }
        let rep = try require(toolbar.bitmapImageRepForCachingDisplay(in: toolbar.bounds))
        appearance.performAsCurrentDrawingAppearance { toolbar.cacheDisplay(in: toolbar.bounds, to: rep) }
        func color(_ point: CGPoint) throws -> NSColor {
            try require(rep.colorAt(x: Int(point.x * CGFloat(rep.pixelsWide) / toolbar.bounds.width), y: Int((toolbar.bounds.height - point.y) * CGFloat(rep.pixelsHigh) / toolbar.bounds.height))?.usingColorSpace(.sRGB))
        }
        let selected = try color(CGPoint(x: blur.frame.minX + 3, y: blur.frame.midY))
        let idle = try color(CGPoint(x: tools[0].frame.minX + 3, y: tools[0].frame.midY))
        check(abs(selected.redComponent - idle.redComponent) + abs(selected.greenComponent - idle.greenComponent) + abs(selected.blueComponent - idle.blueComponent) > 0.25, "selected tool has a persistent distinct background")
        for button in [blur, copyButton] {
            var white = 0
            for y in Int(button.frame.minY + 4)..<Int(button.frame.maxY - 4) {
                for x in Int(button.frame.minX + 4)..<Int(button.frame.maxX - 4) {
                    let pixel = try color(CGPoint(x: x, y: y))
                    if min(pixel.redComponent, pixel.greenComponent, pixel.blueComponent) > 0.9 { white += 1 }
                }
            }
            check(white > 5, "selected tool and primary action have white foregrounds in both themes")
        }
        copyButton.highlight(true)
        appearance.performAsCurrentDrawingAppearance { toolbar.cacheDisplay(in: toolbar.bounds, to: rep) }
        let pressed = try color(CGPoint(x: copyButton.frame.minX + 8, y: copyButton.frame.midY))
        copyButton.highlight(false)
        appearance.performAsCurrentDrawingAppearance { toolbar.cacheDisplay(in: toolbar.bounds, to: rep) }
        let normal = try color(CGPoint(x: copyButton.frame.minX + 8, y: copyButton.frame.midY))
        check(abs(pressed.redComponent - normal.redComponent) + abs(pressed.greenComponent - normal.greenComponent) + abs(pressed.blueComponent - normal.blueComponent) > 0.02, "primary action retains visible press feedback")
    }
    check(copyButton.frame.minX > saveButton.frame.maxX)
    check(copyButton.action == NSSelectorFromString("doneAction"), "copy button uses the existing completion path")
    editor.beginText(at: CGPoint(x: 55, y: 160), value: "pending")
    gear.performClick(nil)
    check(!session.isOpen); expectEqual(writes, 1)
    expectEqual(editor.state.annotations.last?.text, "pending")
    expectEqual(events, [names[0], "copy", "close", names[1], names[2]])

    events.removeAll(); succeeds = false; copied = false
    session.begin(); session.selected()
    gear.performClick(nil)
    check(session.isOpen)
    expectEqual(events, [names[0], "copy"])
    succeeds = true
    gear.performClick(nil)
    check(!session.isOpen)
    expectEqual(events, [names[0], "copy", "copy", "close", names[1], names[2]])

    events.removeAll(); session.begin(); session.selected()
    copyButton.performClick(nil)
    check(!session.isOpen)
    expectEqual(events, [names[0], "copy", "close", names[1]])

    events.removeAll()
    let cancelledID = session.startCapture()
    session.cancelCapture(); session.cancelCapture()
    check(!session.completeCapture(cancelledID))
    expectEqual(events, [names[0], names[1]])
    events.removeAll()
    let failedID = session.startCapture()
    session.failCapture(cancelledID)
    session.failCapture(failedID); session.failCapture(failedID)
    expectEqual(events, [names[0], names[1]])
    for selected in [false, true] {
        events.removeAll()
        let id = session.startCapture()
        check(session.completeCapture(id))
        session.begin()
        if selected { session.selected() }
        let escape = try require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53))
        editor.keyDown(with: escape)
        check(!session.isOpen)
        expectEqual(events.filter { $0 == names[0] }.count, 1)
        expectEqual(events.filter { $0 == names[1] }.count, 1)
        check(!events.contains(names[2]))
    }
    events.removeAll()
    _ = session.startCapture()
    session.discard(); session.discard()
    expectEqual(events, [names[0], names[1]])
}
