import AppKit
import os
import PultCore

private let shotEditorLog = Logger(subsystem: "local.pult", category: "screenshot")

@MainActor final class ShotWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let view = contentView as? ShotEditorView, view.handleKey(event) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor public final class ShotEditorView: NSView, NSTextFieldDelegate {
    public let source: CGImage
    public let scale: CGFloat
    public var dimLevel: Double {
        didSet { needsDisplay = true }
    }
    public private(set) var history: ShotHistory
    public var onFinish: ((ShotFinishReason) -> Void)?
    public var onSelected: (() -> Void)?
    public var otherScreenEditing = false
    public var selectingPreview = false
    public var savedMessage: String? { didSet { positionToolbar(); needsDisplay = true } }
    public var errorMessage: String? { didSet { needsDisplay = true } }
    public var tool: ShotTool = .crop { didSet { updateButtons() } }
    private var color: NSColor = .systemRed
    private var strokeWidth: CGFloat = 3
    private var dragStart: CGPoint?
    private var initialSelection: CGRect = .zero
    private var activeHandle: ShotHandle?
    private var draft: ShotAnnotation?
    private var previewSelection: CGRect?
    private var renderedBase: CGImage?
    private var textField: NSTextField?
    private var textOrigin: CGPoint = .zero
    private let toolbar = NSVisualEffectView()
    private var toolButtons: [NSButton] = []
    private var colorButtons: [NSButton] = []
    private var undoButton: NSButton!
    private var redoButton: NSButton!
    private let colors: [NSColor] = [.systemRed, .systemYellow, .systemGreen, .systemBlue, .black, .white]
    private let colorNames = ["Красный", "Жёлтый", "Зелёный", "Синий", "Чёрный", "Белый"]
    private var isEditing: Bool { history.state.selection.width > 0 && !selectingPreview }
    public var state: ShotState {
        var state = history.state
        if let previewSelection { state.selection = previewSelection }
        if let draft { state.annotations.append(draft) }
        return state
    }
    public init(image: CGImage, size: CGSize, scale: CGFloat, state: ShotState = ShotState(), dimLevel: Double = 0.7) {
        source = image; self.scale = scale; self.dimLevel = dimLevel; history = ShotHistory(state)
        super.init(frame: CGRect(origin: .zero, size: size))
        buildToolbar()
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    public override var acceptsFirstResponder: Bool { true }
    public override func resetCursorRects() { addCursorRect(bounds, cursor: isEditing ? .arrow : .crosshair) }
    public override func draw(_ dirtyRect: NSRect) {
        NSImage(cgImage: source, size: bounds.size).draw(in: bounds)
        let r = state.selection
        if let renderedBase, !r.isEmpty { NSImage(cgImage: renderedBase, size: r.size).draw(in: r) }
        NSGraphicsContext.saveGraphicsState()
        let dim = NSBezierPath(rect: bounds)
        if !r.isEmpty { dim.appendRect(r); dim.windingRule = .evenOdd }
        if savedMessage == nil { NSColor.black.withAlphaComponent(PultSettings.boundedScreenshotDimLevel(dimLevel)).setFill(); dim.fill() }
        if !r.isEmpty {
            NSBezierPath(rect: r).addClip()
            ShotRenderer.drawAnnotations(state.annotations)
        }
        NSGraphicsContext.restoreGraphicsState()
        if !r.isEmpty {
            NSColor.white.setStroke()
            let outline = NSBezierPath(rect: r); outline.lineWidth = 1; outline.stroke()
            let label = "\(Int((r.width * scale).rounded())) × \(Int((r.height * scale).rounded())) px"
            drawLabel(label, at: CGPoint(x: min(bounds.maxX - 175, max(8, r.minX)), y: min(bounds.maxY - 30, r.maxY + 8)))
            if isEditing {
                for handle in ShotHandle.allCases {
                    let p = handle.point(in: r)
                    let box = NSBezierPath(roundedRect: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8), xRadius: 2, yRadius: 2)
                    NSColor.white.setFill(); box.fill(); NSColor.systemBlue.setStroke(); box.lineWidth = 1.5; box.stroke()
                }
            }
        }
        if let savedMessage { drawLabel(savedMessage, at: CGPoint(x: bounds.midX - 280, y: bounds.midY), width: 560, height: 56) }
        if let errorMessage {
            drawLabel(errorMessage, at: CGPoint(x: toolbar.frame.minX, y: min(bounds.maxY - 66, toolbar.frame.maxY + 8)), width: 560, height: 56)
        }
    }
    private func drawLabel(_ value: String, at p: CGPoint, width: CGFloat = 175, height: CGFloat = 28) {
        let box = CGRect(x: p.x, y: p.y, width: width, height: height)
        NSColor.windowBackgroundColor.withAlphaComponent(0.97).setFill()
        NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).fill()
        let style = NSMutableParagraphStyle(); style.lineBreakMode = height > 28 ? .byWordWrapping : .byTruncatingTail
        (value as NSString).draw(in: box.insetBy(dx: 9, dy: 5), withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
    }
    private func button(_ title: String, symbol: String? = nil, action: Selector, frame: CGRect) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        b.frame = frame
        b.toolTip = title
        b.setAccessibilityLabel(title)
        if let symbol {
            b.bezelStyle = .recessed
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .medium))
            b.imagePosition = .imageOnly; b.imageScaling = .scaleNone
        }
        toolbar.addSubview(b)
        return b
    }
    private func buildToolbar() {
        toolbar.material = .popover; toolbar.blendingMode = .withinWindow; toolbar.state = .active
        toolbar.wantsLayer = true; toolbar.layer?.cornerRadius = 12
        toolbar.layer?.borderWidth = 1; toolbar.layer?.borderColor = NSColor.separatorColor.cgColor
        addSubview(toolbar)
        for t in ShotTool.allCases {
            let b = button(t.title, symbol: t.symbol, action: #selector(chooseTool(_:)), frame: CGRect(x: 10 + CGFloat(t.rawValue) * 39, y: 51, width: 36, height: 32))
            b.tag = t.rawValue; b.setButtonType(.toggle); toolButtons.append(b)
        }
        undoButton = button("Отмена ⌘Z", symbol: "arrow.uturn.backward", action: #selector(undoAction), frame: CGRect(x: 330, y: 51, width: 36, height: 32))
        redoButton = button("Повтор ⇧⌘Z", symbol: "arrow.uturn.forward", action: #selector(redoAction), frame: CGRect(x: 369, y: 51, width: 36, height: 32))
        for index in colors.indices {
            let b = button(colorNames[index], action: #selector(chooseColor(_:)), frame: CGRect(x: 10 + CGFloat(index) * 29, y: 10, width: 26, height: 30))
            let swatch = NSImage(size: CGSize(width: 18, height: 18), flipped: false) { [colors] rect in
                colors[index].setFill(); NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
                NSColor.gray.setStroke(); NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).stroke(); return true
            }
            b.isBordered = false; b.imageScaling = .scaleNone
            b.wantsLayer = true; b.layer?.cornerRadius = 5
            b.image = swatch; b.imagePosition = .imageOnly; b.tag = index; b.setButtonType(.toggle); colorButtons.append(b)
        }
        let widths = NSSegmentedControl(labels: ["Тонко", "Средне", "Толсто"], trackingMode: .selectOne, target: self, action: #selector(chooseWidth(_:)))
        widths.frame = CGRect(x: 195, y: 10, width: 210, height: 30); widths.selectedSegment = 1
        widths.toolTip = "Толщина штриха"; toolbar.addSubview(widths)
        _ = button("Сохранить ⌃S", symbol: nil, action: #selector(saveAction), frame: CGRect(x: 415, y: 51, width: 135, height: 32))
        _ = button("Готово", symbol: nil, action: #selector(doneAction), frame: CGRect(x: 415, y: 10, width: 135, height: 30))
        let copyHint = NSTextField(labelWithString: "⌃C — скопировать и закрыть")
        copyHint.font = .systemFont(ofSize: 11)
        copyHint.textColor = .secondaryLabelColor
        copyHint.alignment = .right
        copyHint.frame = CGRect(x: 290, y: 91, width: 260, height: 18)
        toolbar.addSubview(copyHint)
    }
    private func updateButtons() {
        for b in toolButtons { b.state = b.tag == tool.rawValue ? .on : .off }
        for b in colorButtons {
            b.state = colors[b.tag] == color ? .on : .off
            b.layer?.borderWidth = b.state == .on ? 2 : 0
            b.layer?.borderColor = NSColor.controlAccentColor.cgColor
        }
        undoButton?.isEnabled = history.canUndo; redoButton?.isEnabled = history.canRedo
    }
    private func positionToolbar() {
        let r = state.selection, size = CGSize(width: 560, height: 118)
        let x = min(bounds.maxX - size.width - 8, max(8, r.midX - size.width / 2))
        var y = r.minY - size.height - 14
        if y < 8 { y = r.maxY + 40 }
        if y + size.height > bounds.maxY - 8 { y = max(8, r.minY + 14) }
        y = min(bounds.maxY - size.height - 8, y)
        toolbar.frame = CGRect(origin: CGPoint(x: max(0, x), y: max(0, y)), size: size)
        toolbar.isHidden = !isEditing || savedMessage != nil
    }
    private func refresh() {
        renderedBase = try? ShotRenderer.sanitized(source, state: state, size: bounds.size, scale: scale)
        updateButtons(); positionToolbar(); needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }
    @objc private func chooseTool(_ sender: NSButton) { commitText(); tool = ShotTool(rawValue: sender.tag) ?? .crop; window?.makeFirstResponder(self) }
    @objc private func chooseColor(_ sender: NSButton) { commitText(); color = colors[sender.tag]; updateButtons() }
    @objc private func chooseWidth(_ sender: NSSegmentedControl) { commitText(); strokeWidth = [CGFloat(1.5), 3, 6][sender.selectedSegment] }
    @objc private func undoAction() { commitText(); history.undo(); refresh() }
    @objc private func redoAction() { commitText(); history.redo(); refresh() }
    @objc private func saveAction() { finish(save: true) }
    @objc private func doneAction() { finish(save: false) }
    public func finish(save: Bool) { finish(reason: save ? .save : .done) }
    private func finish(reason: ShotFinishReason) { commitText(); onFinish?(reason) }
    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.keyCode == 8, flags == .control || flags == .command {
            if isEditing || otherScreenEditing { finish(save: false) }
            return true
        }
        if event.keyCode == 1, flags == .control { finish(save: true); return true }
        if event.keyCode == 6, flags == .command { undoAction(); return true }
        if event.keyCode == 6, flags == [.command, .shift] { redoAction(); return true }
        if event.keyCode == 53 { finish(reason: .escape); return true }
        if event.keyCode == 36 || event.keyCode == 76 {
            if textField != nil { commitText() } else { finish(reason: .returnKey) }
            return true
        }
        return false
    }
    public override func keyDown(with event: NSEvent) { if !handleKey(event) { super.keyDown(with: event) } }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override func mouseDown(with event: NSEvent) {
        shotEditorLog.notice("mouse down")
        guard savedMessage == nil else { return }
        if otherScreenEditing { finish(reason: .outside); return }
        window?.makeKeyAndOrderFront(nil)
        let p = convert(event.locationInWindow, from: nil)
        commitText()
        window?.makeFirstResponder(self)
        dragStart = p; initialSelection = history.state.selection
        if !isEditing { previewSelection = .zero; return }
        activeHandle = ShotHandle.allCases.first { h in
            let v = h.point(in: initialSelection)
            return abs(v.x - p.x) <= 7 && abs(v.y - p.y) <= 7
        }
        if activeHandle != nil { return }
        guard initialSelection.contains(p) else { finish(reason: .outside); return }
        if tool == .crop { return }
        if tool == .text { beginText(at: p); dragStart = nil; return }
        if tool == .number {
            var next = history.state
            next.annotations.append(ShotAnnotation(tool: .number, points: [p], color: color, width: strokeWidth, number: history.nextNumber))
            history.commit(next); dragStart = nil; refresh(); return
        }
        draft = ShotAnnotation(tool: tool, points: [p], color: color, width: strokeWidth)
    }
    public override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let raw = convert(event.locationInWindow, from: nil)
        let p = CGPoint(x: min(bounds.maxX, max(0, raw.x)), y: min(bounds.maxY, max(0, raw.y)))
        if !isEditing {
            previewSelection = ShotGeometry.selection(from: start, to: p, bounds: bounds, scale: scale)
        } else if let handle = activeHandle {
            previewSelection = ShotGeometry.resize(initialSelection, handle: handle, to: p, bounds: bounds, scale: scale)
        } else if tool == .crop {
            previewSelection = ShotGeometry.move(initialSelection, delta: CGPoint(x: p.x - start.x, y: p.y - start.y), bounds: bounds, scale: scale)
        } else if draft != nil {
            if tool == .pencil || tool == .marker { draft?.points.append(p) }
            else { draft?.points = [start, p] }
        }
        refresh()
    }
    public override func mouseUp(with event: NSEvent) {
        shotEditorLog.notice("mouse up\(self.dragStart == nil ? " without drag" : "", privacy: .public)")
        guard dragStart != nil else { return }
        defer { dragStart = nil; activeHandle = nil; draft = nil; previewSelection = nil; refresh() }
        if !isEditing {
            guard let r = previewSelection, r.width >= 3, r.height >= 3 else { return }
            history = ShotHistory(ShotState(selection: r)); selectingPreview = false; onSelected?()
        } else if let r = previewSelection {
            var next = history.state; next.selection = r; history.commit(next)
        } else if let a = draft {
            if [.rectangle, .blur, .arrow].contains(a.tool), a.points.count < 2 || (a.rect.width < 1 && a.rect.height < 1) { return }
            var next = history.state; next.annotations.append(a); history.commit(next)
        }
    }
    public func beginText(at p: CGPoint, value: String = "") {
        commitText(); textOrigin = p
        let f = NSTextField(string: value)
        f.font = NSFont.systemFont(ofSize: 17 + strokeWidth * 2, weight: .semibold)
        f.placeholderString = "Введите текст"
        f.frame = CGRect(x: p.x, y: p.y, width: max(40, min(360, bounds.maxX - p.x)), height: 34 + strokeWidth * 2)
        f.delegate = self; f.isEditable = true; f.isSelectable = true
        textField = f; addSubview(f); window?.makeFirstResponder(f)
    }
    public func commitText() {
        guard let f = textField else { return }
        let value = f.stringValue
        textField = nil; f.delegate = nil; f.removeFromSuperview()
        if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var next = history.state
            next.annotations.append(ShotAnnotation(tool: .text, points: [textOrigin], color: color, width: strokeWidth, text: value))
            history.commit(next)
        }
        window?.makeFirstResponder(self); refresh()
    }
    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) { commitText(); return true }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { finish(reason: .escape); return true }
        return false
    }
    public func controlTextDidEndEditing(_ obj: Notification) { commitText() }
    public func replaceState(_ state: ShotState) { commitText(); history = ShotHistory(state); refresh() }
}
