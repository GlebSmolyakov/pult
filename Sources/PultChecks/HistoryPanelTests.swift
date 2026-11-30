import AppKit
import ClipboardModule

@MainActor func historyPanelChecks() throws {
    for (width, height) in [(1728.0, 1080.0), (1440, 900), (1280, 720), (1024, 640)] {
        let frame = CGRect(x: 120, y: 40, width: width, height: height)
        let size = historyPanelSize(visibleFrame: frame)
        check(size.width * size.height <= width * height / 3 + 0.001, "panel area")
        check(size.width <= width * 0.9, "panel width")
        check(size.height <= height * 0.9, "panel height")
        check(abs(size.width / size.height - 880.0 / 520.0) < 0.000001, "panel aspect ratio")
        if width > 1024 { check(size.width >= 560 && size.height >= 360, "panel minimum when feasible") }
    }
    expectEqual(historyPanelSize(visibleFrame: CGRect(x: 0, y: 0, width: 3000, height: 2000)), CGSize(width: 880, height: 520))
    _ = NSApplication.shared
    let store = try makeStore()
    let model = HistoryModel(store: store)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3456, pixelsHigh: 2234, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let png = rep.representation(using: .png, properties: [:]), let clip = classify(Snapshot(items: [SnapshotItem(reps: [Representation(type: "public.png", data: png)])], sourceBundleID: "com.apple.Safari")) else { throw CheckFailure() }
    let id = try store.upsert(clip, source: "com.apple.Safari")
    let longText = String(repeating: "Длинный текст должен переноситься внутри предпросмотра. ", count: 100)
    let textClip = try require(classify(Snapshot(items: [SnapshotItem(reps: [Representation(type: "public.utf8-plain-text", data: Data(longText.utf8))])], sourceBundleID: nil)))
    try store.upsert(textClip, source: nil)
    model.records = try store.list()
    var pastes: [([Int64], Bool)] = []
    var drafts: [SnippetDraft] = []
    let rendering = HistoryPanelRendering(model: model, visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), destinationName: "Почта", destinationBundleID: "com.apple.mail", onPaste: { pastes.append(($0, $1)) }, onCreateSnippet: { drafts.append($0) })
    for (index, screen) in [CGSize(width: 1728, height: 1080), CGSize(width: 1440, height: 900), CGSize(width: 1280, height: 720), CGSize(width: 1024, height: 640)].enumerated() {
        let visible = CGRect(origin: CGPoint(x: 100, y: 40), size: screen)
        rendering.visibleFrame = visible
        NotificationCenter.default.post(name: index.isMultiple(of: 2) ? NSWindow.didChangeScreenNotification : NSApplication.didChangeScreenParametersNotification, object: index.isMultiple(of: 2) ? rendering.window : NSApp)
        rendering.window.contentView?.layoutSubtreeIfNeeded()
        let ideal = historyPanelSize(visibleFrame: visible)
        expectEqual(rendering.window.frame.size, CGSize(width: floor(ideal.width), height: floor(ideal.height)))
        expectEqual(rendering.window.contentView?.bounds.size, rendering.window.frame.size)
        check(abs(rendering.window.frame.midX - visible.midX) < 1 && abs(rendering.window.frame.midY - visible.midY) < 1, "screen change recenters panel")
        check(visible.contains(rendering.window.frame), "changed screen contains panel")
    }
    rendering.visibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
    NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
    rendering.window.contentView?.layoutSubtreeIfNeeded()
    check(allSubviews(rendering.window.contentView).compactMap { $0 as? NSTextField }.contains { $0.stringValue == "Вставится в:" }, "paste destination prefix")
    check(allSubviews(rendering.window.contentView).compactMap { $0 as? NSTextField }.contains { $0.stringValue == "Почта" }, "paste destination name")
    for text in allSubviews(rendering.window.contentView).compactMap({ $0 as? NSTextView }) {
        if let scroll = text.enclosingScrollView {
            check(text.frame.width <= scroll.contentSize.width + 0.01, "preview text fits scroll width")
            check((text.textContainer?.containerSize.width ?? .greatestFiniteMagnitude) <= text.frame.width, "preview text wraps")
        }
    }
    let before = rendering.window.frame
    model.records = try store.list()
    rendering.select(ids: [id])
    let deadline = Date().addingTimeInterval(5)
    while !rendering.isReady && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    check(rendering.isReady, "large preview completed")
    rendering.window.contentView?.layoutSubtreeIfNeeded()
    check(rendering.window.frame == before, "panel frame before \(before), after \(rendering.window.frame)")
    check(allSubviews(rendering.window.contentView).compactMap { $0 as? NSButton }.contains { $0.keyEquivalentModifierMask == [.shift] && !$0.isEnabled }, "image cannot paste as text")
    let textReturn = try require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.shift], timestamp: 0, windowNumber: rendering.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
    check(rendering.handleKeyEvent(textReturn), "image Shift-Return is handled")
    check(pastes.isEmpty, "image Shift-Return rejects paste at handler")
    let textButton = try require(allSubviews(rendering.window.contentView).compactMap { $0 as? NSButton }.first { $0.keyEquivalentModifierMask == [.shift] })
    check(NSApp.sendAction(try require(textButton.action), to: textButton.target, from: textButton), "invoke text action independently of button enabled state")
    check(pastes.isEmpty, "image direct text action rejects paste")
    check(rendering.rowMenu()?.items.contains { $0.title == "Сохранить как шаблон…" } == false, "image has no save template menu")
    let images = allSubviews(rendering.window.contentView).compactMap { $0 as? NSImageView }.filter { $0.image != nil && $0.bounds.width > 100 }
    check(!images.isEmpty, "large image reached preview")
    for image in images {
        check(image.bounds.width <= before.width && image.bounds.height <= before.height, "image fits panel")
        check(image.imageScaling == .scaleProportionallyDown, "image only scales down")
    }
    let first = try insert(store, "Первая строка", now: Date().timeIntervalSince1970)
    let second = try insert(store, "Вторая строка", now: Date().timeIntervalSince1970 + 1)
    model.records = try store.list()
    rendering.select(ids: [first])
    rendering.handleKeyEvent(textReturn)
    expectEqual(pastes.last?.0, [first])
    check(pastes.last?.1 == true, "text Shift-Return invokes plain text paste")
    rendering.select(ids: [first, second])
    rendering.window.contentView?.layoutSubtreeIfNeeded()
    let views = allSubviews(rendering.window.contentView)
    check(views.compactMap { $0 as? NSTextView }.contains { $0.string == "Вторая строка\nПервая строка" }, "joined preview follows insertion order")
    check(views.compactMap { $0 as? NSTextField }.contains { $0.stringValue == "2 записи — вставятся одним текстом" }, "joined preview title")
    let buttons = views.compactMap { $0 as? NSButton }
    let normalReturn = try require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: rendering.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
    rendering.handleKeyEvent(normalReturn)
    expectEqual(pastes.last?.0, [second, first])
    check(pastes.last?.1 == false, "multiple insertion follows preview order")
    check(buttons.contains { $0.title == "Вставить 2 ↩" && $0.isEnabled && $0.keyEquivalent == "\r" && $0.keyEquivalentModifierMask.isEmpty }, "visible default insertion button")
    check(buttons.contains { $0.cell === rendering.window.defaultButtonCell && $0.isBordered && $0.bezelColor == .controlAccentColor }, "accent default insertion button")
    check(buttons.contains { $0.title == "Только текст ⇧↩" && $0.isEnabled && $0.keyEquivalentModifierMask == [.shift] }, "visible plain text action")
    if let primary = buttons.first(where: { $0.keyEquivalent == "\r" && $0.keyEquivalentModifierMask.isEmpty }), let secondary = buttons.first(where: { $0.keyEquivalentModifierMask == [.shift] }) {
        check(primary.bounds.width >= secondary.bounds.width && primary.bounds.height >= secondary.bounds.height, "primary button is at least the ordinary button size")
        try checkInactiveButton(primary)
    } else { throw CheckFailure() }
    rendering.select(ids: [first, id])
    check(buttons.filter { $0.keyEquivalent == "\r" }.allSatisfy { !$0.isEnabled }, "mixed image selection cannot join")
    check(rendering.rowMenu()?.items.first(where: { $0.title == "Склеить" })?.isEnabled == false, "mixed image join menu disabled")
    check(rendering.window.frame == before, "multiple selection keeps panel frame")
    let fileItems = ["file:///tmp/one%20two.txt", "file:///tmp/three.txt"].map { SnapshotItem(reps: [Representation(type: "public.file-url", data: Data($0.utf8))]) }
    let fileClip = try require(classify(Snapshot(items: fileItems, sourceBundleID: "invalid.pult.checks.Telegram")))
    let fileID = try store.upsert(fileClip, source: "invalid.pult.checks.Telegram")
    model.records = try store.list()
    rendering.select(ids: [fileID])
    rendering.handleKeyEvent(textReturn)
    expectEqual(pastes.last?.0, [fileID])
    check(pastes.last?.1 == true, "file text action reaches handler")
    check(rendering.rowMenu()?.items.contains { $0.title == "Сохранить как шаблон…" } == false, "files have no save template menu")
    check(buttons.contains { $0.keyEquivalentModifierMask == [.shift] && $0.isEnabled }, "files can paste as text")
    expectEqual(plainTextForPaste(kind: fileClip.kind, text: fileClip.text, items: try store.representations(id: fileID)), "/tmp/one two.txt\n/tmp/three.txt")
    let fallbackFooter = allSubviews(rendering.window.contentView).compactMap { $0 as? NSTextField }.first { $0.stringValue.hasPrefix("Telegram · ") }
    check(fallbackFooter != nil, "missing source application uses readable bundle suffix")
    check(fallbackFooter?.superview?.subviews.compactMap { $0 as? NSImageView }.contains { $0.image != nil && $0.bounds.width == 24 } == true, "missing source application has a generic icon")
    let now = Date().timeIntervalSince1970
    for index in 0..<15 { _ = try insert(store, "Запись для прокрутки \(index)", now: now - Double(index + 1)) }
    let secretText = "glpat-" + String(repeating: "b", count: 20)
    let secretClip = try require(classify(Snapshot(items: [SnapshotItem(reps: [Representation(type: "public.utf8-plain-text", data: Data(secretText.utf8))])], sourceBundleID: nil)))
    let secretID = try store.upsert(secretClip, source: nil, now: now - 36 * 60)
    model.records = try store.list()
    rendering.select(ids: [secretID])
    rendering.window.contentView?.layoutSubtreeIfNeeded()
    let table = try require(allSubviews(rendering.window.contentView).compactMap { $0 as? NSTableView }.first)
    let selectedRow = try require(table.rowView(atRow: table.selectedRow, makeIfNecessary: true))
    check(selectedRow.isSelected, "secret row remains selected after scrolling into view")
    check(selectedRow.visibleRect.height > 0, "selected secret row is visible")
    try checkSelectionFill(table: table, root: rendering.window.contentView!)
    check(allSubviews(rendering.window.contentView).compactMap { $0 as? NSTextView }.contains { $0.string == "Ключ доступа скрыт — вставится целиком\nУдалится из истории через 24 мин" }, "secret preview explains full insertion and history expiry")
    let secretRecord = try require(model.records.first { $0.id == secretID })
    check(SnippetDraft(record: secretRecord) == nil, "secret cannot become template")
    check(rendering.rowMenu()?.items.contains { $0.title == "Сохранить как шаблон…" } == false, "secret has no save template menu")
    let secretRowIndex = table.selectedRow
    rendering.select(ids: [model.records[model.records.count - 2].id])
    rendering.window.contentView?.layoutSubtreeIfNeeded()
    check(!selectedRow.isSelected, "previous secret row is deselected")
    try checkSelectionFill(table: table, root: rendering.window.contentView!)
    try checkSelectionFill(table: table, root: rendering.window.contentView!, row: secretRowIndex, selected: false)
    check(rendering.window.frame == before, "destination and secret keep panel frame")
    let longRecord = try require(model.records.first { $0.text == longText })
    rendering.select(ids: [longRecord.id])
    let templateItem = try require(rendering.rowMenu()?.items.first { $0.title == "Сохранить как шаблон…" })
    check(NSApp.sendAction(try require(templateItem.action), to: templateItem.target, from: templateItem), "save template menu reaches handler")
    expectEqual(drafts.count, 1)
    expectEqual(drafts.first?.title, String(longText.prefix(40)))
    expectEqual(drafts.first?.text, longText)
    rendering.select(ids: [secretID])
    NSApp.sendAction(try require(templateItem.action), to: templateItem.target, from: templateItem)
    expectEqual(drafts.count, 1)
    let url = "https://example.org/" + String(repeating: "long-path/", count: 12) + "last-page?utm_source=test"
    let urlID = try insert(store, url, now: now + 2)
    model.records = try store.list()
    rendering.select(ids: [urlID])
    rendering.window.contentView?.layoutSubtreeIfNeeded()
    let urlRecord = try require(model.records.first { $0.id == urlID })
    expectEqual(urlRecord.kind, .url)
    expectEqual(SnippetDraft(record: urlRecord)?.text, url)
    check(allSubviews(rendering.window.contentView).compactMap { $0 as? NSTextField }.contains { $0.stringValue == url && $0.lineBreakMode == .byTruncatingMiddle && $0.maximumNumberOfLines == 2 }, "URL list label truncates middle")
    let urlItem = try require(rendering.rowMenu()?.items.first { $0.title == "Сохранить как шаблон…" })
    NSApp.sendAction(try require(urlItem.action), to: urlItem.target, from: urlItem)
    expectEqual(drafts.last?.text, url)
    expectEqual(drafts.last?.title, String(url.prefix(40)))
}

@MainActor private func checkSelectionFill(table: NSTableView, root: NSView, row: Int? = nil, selected: Bool = true) throws {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(root.bounds.width * 2), pixelsHigh: Int(root.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { throw CheckFailure() }
    bitmap.size = root.bounds.size
    root.cacheDisplay(in: root.bounds, to: bitmap)
    let rect = table.rect(ofRow: row ?? table.selectedRow)
    let point = root.convert(NSPoint(x: rect.maxX - 40, y: rect.midY), from: table)
    let color = try require(bitmap.colorAt(x: Int(point.x * 2), y: Int((root.isFlipped ? point.y : root.bounds.maxY - point.y) * 2))?.usingColorSpace(.deviceRGB))
    let expected = try require((selected ? NSColor.unemphasizedSelectedContentBackgroundColor : table.backgroundColor).usingColorSpace(.deviceRGB))
    check(abs(color.redComponent - expected.redComponent) < 0.05 && abs(color.greenComponent - expected.greenComponent) < 0.05 && abs(color.blueComponent - expected.blueComponent) < 0.05, "scrolled row selection fill matches selected=\(selected): \(color), expected \(expected)")
}

@MainActor private func checkInactiveButton(_ button: NSButton) throws {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(button.bounds.width * 2), pixelsHigh: Int(button.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { throw CheckFailure() }
    bitmap.size = button.bounds.size
    button.effectiveAppearance.performAsCurrentDrawingAppearance {
        button.cacheDisplay(in: button.bounds, to: bitmap)
    }
    let accent = try require(NSColor.controlAccentColor.usingColorSpace(.deviceRGB))
    var accentPixels = 0
    var whitePixels = 0
    for y in (bitmap.pixelsHigh / 3)..<(bitmap.pixelsHigh * 2 / 3) {
        for x in (bitmap.pixelsWide / 10)..<(bitmap.pixelsWide * 9 / 10) {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.alphaComponent > 0.9 else { continue }
            if abs(color.redComponent - accent.redComponent) < 0.05 && abs(color.greenComponent - accent.greenComponent) < 0.05 && abs(color.blueComponent - accent.blueComponent) < 0.05 { accentPixels += 1 }
            if color.redComponent > 0.95 && color.greenComponent > 0.95 && color.blueComponent > 0.95 { whitePixels += 1 }
        }
    }
    check(!NSApp.isActive && !button.window!.isVisible, "button rendering check uses inactive hidden panel")
    check(accentPixels > 20, "inactive primary button has accent fill")
    check(whitePixels > 5, "inactive primary button has white text")
}

@MainActor private func allSubviews(_ view: NSView?) -> [NSView] {
    guard let view else { return [] }
    return view.subviews.flatMap { [$0] + allSubviews($0) }
}
