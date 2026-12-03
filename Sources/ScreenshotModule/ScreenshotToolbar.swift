import AppKit

@MainActor public enum ShotToolbarStyle {
    public static let size = CGSize(width: 634, height: 96)
    public static let tools: [ShotTool] = [.crop, .rectangle, .arrow, .text, .blur, .marker, .pencil, .number]
    public static var thicknessBackground: NSColor { dark ? NSColor(srgbRed: 0.9, green: 0.9, blue: 0.9, alpha: 1) : NSColor(srgbRed: 0.22, green: 0.22, blue: 0.22, alpha: 1) }
    public static var thicknessForeground: NSColor { dark ? NSColor(srgbRed: 0.11, green: 0.11, blue: 0.11, alpha: 1) : .white }
    private static var dark: Bool { NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
    static var disabledForeground: NSColor { dark ? .disabledControlTextColor : lightColor(.tertiaryLabelColor) }
    static var separator: NSColor { dark ? .separatorColor : lightColor(.separatorColor) }
    private static func lightColor(_ color: NSColor) -> NSColor {
        var resolved = color
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance { resolved = color.usingColorSpace(.sRGB) ?? color }
        return resolved
    }
    public static func luminance(_ color: NSColor) -> CGFloat {
        guard let rgb = color.usingColorSpace(.sRGB) else { return 0 }
        func linear(_ component: CGFloat) -> CGFloat { component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
    }
    static var actionBackground: NSColor {
        let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        var low: CGFloat = 0, high: CGFloat = 1
        if 1.05 / (luminance(accent) + 0.05) < 4.5 {
            for _ in 0..<16 {
                let middle = (low + high) / 2
                let color = NSColor(srgbRed: accent.redComponent * middle, green: accent.greenComponent * middle, blue: accent.blueComponent * middle, alpha: 1)
                if 1.05 / (luminance(color) + 0.05) >= 4.6 { low = middle } else { high = middle }
            }
        } else { low = 1 }
        return NSColor(srgbRed: accent.redComponent * low, green: accent.greenComponent * low, blue: accent.blueComponent * low, alpha: 1)
    }
}

@MainActor final class ShotToolbarSeparator: NSView {
    override func draw(_ dirtyRect: NSRect) {
        ShotToolbarStyle.separator.setFill()
        bounds.fill()
    }
}

@MainActor final class ShotSecondaryButtonCell: NSButtonCell {
    override func drawBezel(withFrame frame: NSRect, in controlView: NSView) {
        super.drawBezel(withFrame: frame.insetBy(dx: -3, dy: -4), in: controlView)
    }
}

@MainActor final class ShotToolbarButton: NSButton {
    var swatch: NSColor?
    var primary = false
    private var hovering = false
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: primary ? 5 : 6, yRadius: primary ? 5 : 6).fill() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        if isBordered { super.draw(dirtyRect); return }
        let selected = isEnabled && state == .on
        var background: NSColor
        if primary || selected && swatch == nil {
            background = primary ? ShotToolbarStyle.actionBackground : .controlAccentColor
            if isEnabled && (isHighlighted || hovering) {
                background = background.blended(withFraction: isHighlighted ? 0.1 : 0.05, of: .black) ?? background
            }
        }
        else if isEnabled && (isHighlighted || hovering) { background = NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.14 : 0.07) }
        else { background = image == nil && swatch == nil ? NSColor.labelColor.withAlphaComponent(0.06) : .clear }
        background.setFill()
        let shape = NSBezierPath(roundedRect: bounds, xRadius: primary ? 5 : 6, yRadius: primary ? 5 : 6)
        shape.fill()
        if let swatch {
            let circle = CGRect(x: bounds.midX - 8, y: bounds.midY - 8, width: 16, height: 16)
            let transform = NSGraphicsContext.current?.cgContext.ctm ?? .identity
            let pixel = 1 / max(abs(transform.a), abs(transform.d), 1)
            let ink: NSColor = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .white : .black
            let outline = isEnabled ? ink : ink.withAlphaComponent(0.3)
            (isEnabled ? swatch : swatch.withAlphaComponent(0.3)).setFill(); NSBezierPath(ovalIn: circle).fill()
            outline.setStroke()
            let edge = NSBezierPath(ovalIn: circle.insetBy(dx: pixel / 2, dy: pixel / 2)); edge.lineWidth = pixel; edge.stroke()
            if selected {
                let ring = NSBezierPath(ovalIn: circle.insetBy(dx: -3, dy: -3))
                outline.setStroke(); ring.lineWidth = 2 + 2 * pixel; ring.stroke()
                NSColor.controlAccentColor.setStroke()
                ring.lineWidth = 2; ring.stroke()
            }
            return
        }
        let foreground = !isEnabled ? ShotToolbarStyle.disabledForeground : primary || selected ? .white : NSColor.labelColor
        if let image {
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: foreground]
            let titleSize = (title as NSString).size(withAttributes: attributes)
            let showsTitle = imagePosition == .imageLeading
            let contentWidth = showsTitle ? 16 + 6 + titleSize.width : 16
            let iconRect = CGRect(x: bounds.midX - contentWidth / 2, y: bounds.midY - 8, width: 16, height: 16)
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            image.draw(in: iconRect)
            foreground.setFill(); iconRect.fill(using: .sourceIn)
            context.endTransparencyLayer()
            if showsTitle { (title as NSString).draw(at: CGPoint(x: iconRect.maxX + 6, y: bounds.midY - titleSize.height / 2), withAttributes: attributes) }
        } else {
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: foreground]
            let size = (title as NSString).size(withAttributes: attributes)
            (title as NSString).draw(at: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: attributes)
        }
    }
}

@MainActor final class ShotToolbarPanel: NSVisualEffectView {
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
}

@MainActor final class ShotWidthControl: NSSegmentedControl {
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill() }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.06).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        for index in 0..<segmentCount {
            let rect = CGRect(x: CGFloat(index) * bounds.width / CGFloat(segmentCount), y: 0, width: bounds.width / CGFloat(segmentCount), height: bounds.height)
            if isEnabled && index == selectedSegment {
                let fill = ShotToolbarStyle.thicknessBackground
                fill.setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5).fill()
            }
            let attributes: [NSAttributedString.Key: Any] = [.font: font ?? NSFont.systemFont(ofSize: 13), .foregroundColor: !isEnabled ? ShotToolbarStyle.disabledForeground : index == selectedSegment ? ShotToolbarStyle.thicknessForeground : NSColor.labelColor]
            let text = (label(forSegment: index) ?? "") as NSString
            let size = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attributes)
        }
    }
}
