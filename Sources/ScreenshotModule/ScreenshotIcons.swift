import AppKit

@MainActor public enum ScreenshotIcons {
    public static func blur() -> NSImage {
        let image = NSImage(size: CGSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            let letter = NSBezierPath()
            letter.move(to: CGPoint(x: 2, y: 3))
            letter.line(to: CGPoint(x: 6.5, y: 15))
            letter.line(to: CGPoint(x: 7.5, y: 15))
            letter.line(to: CGPoint(x: 12, y: 3))
            letter.move(to: CGPoint(x: 3.5, y: 7))
            letter.line(to: CGPoint(x: 10.5, y: 7))
            letter.lineWidth = 2
            letter.lineJoinStyle = .round
            letter.stroke()
            let circle = CGRect(x: 7.2, y: 0.2, width: 10.6, height: 10.6)
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            context.setBlendMode(.clear)
            context.fillEllipse(in: circle.insetBy(dx: -0.5, dy: -0.5))
            context.setBlendMode(.normal)
            let colors = [CGFloat(0.72), 0.72, 0.62, 0.32, 0].map { NSColor.black.withAlphaComponent($0).cgColor }
            let center = CGPoint(x: circle.midX, y: circle.midY)
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 0.35, 0.55, 0.8, 1]) {
                context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: circle.width / 2, options: [])
            }
            context.restoreGState()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Размытие"
        return image
    }
}
