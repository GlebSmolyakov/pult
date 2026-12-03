import AppKit
import QuartzCore
import Metal
import BrathArt
import BrathCore
import os

enum BrathLog {
    static let logger = Logger(subsystem: "local.pult.brath", category: "brath")

    static func cue(_ cue: BrathCue) {
        let name: String
        switch cue {
        case .pose(.run): name = "pose run"
        case .pose(.eat): name = "pose eat"
        case .pose(.sleep): name = "pose sleep"
        case .pose(.hop): name = "pose hop"
        case .pose(.squint): name = "pose squint"
        case .pose(.sad): name = "pose sad"
        case .pose(.portrait): name = "pose portrait"
        case .glow(.eat): name = "glow eat"
        case .glow(.snap): name = "glow snap"
        case .glow(.fallAsleep): name = "glow fallAsleep"
        case .expand: name = "expand"
        case .collapse: name = "collapse"
        case .hide: name = "hide"
        case .show: name = "show"
        case .peek(.left): name = "peek left"
        case .peek(.right): name = "peek right"
        case .hideBehindNotch: name = "hideBehindNotch"
        }
        logger.notice("cue \(name, privacy: .public)")
    }
}

@MainActor
public class BrathPanel: NSPanel {
    public static let overlayLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)

    public static func unconstrainedFrame(_ frame: NSRect) -> NSRect { frame }

    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        Self.unconstrainedFrame(frameRect)
    }
}

@MainActor
public final class NotchWindow: BrathPanel {
    private let surface = BrathSurface()
    private let spriteLayer = CALayer()
    private let cardLayer = CALayer()
    private let shapeLayer = CAShapeLayer()
    private var glowLayer: CALayer?
    private var glowWindow: NSPanel?
    private var glow: BrathGlow?
    private var glowEvent: BrathGlowEvent?
    private var glowStart: TimeInterval = 0
    private var notch: CGRect
    private var side: BrathSide?
    private var expanded = false
    private var pose: BrathPose = .run(frame: 0)
    private var lastFrame: TimeInterval = -.infinity
    private var images: [String: CGImage] = [:]
    private var cardNeeds: BrathNeeds?
    private var cardAsleep = false
    public var onHover: ((Bool) -> Void)?
    public var reduceMotion = false {
        didSet {
            if reduceMotion { surface.layer?.removeAnimation(forKey: "раскрытие") }
            lastFrame = -.infinity
            glowLayer?.contents = nil
        }
    }

    public static func windowFrame(notch: CGRect, side: BrathSide?, expanded: Bool) -> CGRect {
        let local = CGRect(x: notch.minX, y: 0, width: notch.width, height: notch.height)
        var rect = expanded ? BrathGeometry.expanded(notch: local) : local
        if !expanded, let side {
            let compact = BrathGeometry.compact(notch: local)
            rect = side == .left
                ? CGRect(x: compact.minX, y: 0, width: notch.width + BrathGeometry.wingWidth, height: compact.height)
                : CGRect(x: notch.minX, y: 0, width: notch.width + BrathGeometry.wingWidth, height: compact.height)
        }
        rect.origin.y = notch.maxY - rect.height
        return rect
    }

    public init(notch: CGRect) {
        self.notch = notch
        super.init(contentRect: notch, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenNone]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isFloatingPanel = true
        level = Self.overlayLevel
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        surface.wantsLayer = true
        surface.layer?.isGeometryFlipped = true
        contentView = surface
        shapeLayer.fillColor = NSColor.black.cgColor
        surface.layer?.addSublayer(shapeLayer)
        spriteLayer.magnificationFilter = .nearest
        spriteLayer.minificationFilter = .nearest
        surface.layer?.addSublayer(spriteLayer)
        surface.layer?.addSublayer(cardLayer)
        layoutForm(animated: false)
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public func apply(_ cue: BrathCue, now: TimeInterval) {
        switch cue {
        case .pose(let value): pose = value; lastFrame = -.infinity
        case .glow(let event):
            stopGlow()
            guard isVisible else { return }
            guard let renderer = BrathGlow(device: MTLCreateSystemDefaultDevice()) else {
                BrathLog.logger.notice("glow unavailable")
                return
            }
            glow = renderer
            glowEvent = event
            glowStart = now
            let overlay = CALayer()
            glowLayer = overlay
            let window = BrathPanel(contentRect: frame.insetBy(dx: -8, dy: -8), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.level = level
            window.collectionBehavior = collectionBehavior
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.isReleasedWhenClosed = false
            let view = BrathSurface(frame: CGRect(origin: .zero, size: window.frame.size))
            view.wantsLayer = true
            view.layer?.isGeometryFlipped = true
            view.layer?.addSublayer(overlay)
            window.contentView = view
            glowWindow = window
            addChildWindow(window, ordered: .above)
            window.orderFrontRegardless()
            BrathLog.logger.notice("glow start")
        case .expand:
            expanded = true
            layoutForm(animated: true)
        case .collapse:
            expanded = false
            layoutForm(animated: true)
        case .peek(let value):
            side = value
            layoutForm(animated: false)
        case .hideBehindNotch:
            side = nil
            layoutForm(animated: false)
        case .hide:
            stopGlow()
            orderOut(nil)
        case .show: orderFrontRegardless()
        }
    }

    public func animate(now: TimeInterval, needs: BrathNeeds, asleep: Bool) {
        guard isVisible && isOnActiveSpace else { stopGlow(); return }
        let point = CGPoint(x: NSEvent.mouseLocation.x - frame.minX, y: frame.maxY - NSEvent.mouseLocation.y)
        let inside = surface.bounds.contains(point) && surface.shape?.contains(point) == true
        ignoresMouseEvents = !inside
        onHover?(inside)
        let rate: Double = asleep ? 2 : 10
        guard !lastFrame.isFinite || Int(now * rate) != Int(lastFrame * rate) else { return }
        lastFrame = now
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if expanded {
            spriteLayer.isHidden = true
            cardLayer.isHidden = false
            if cardNeeds != needs || cardAsleep != asleep || cardLayer.contents == nil {
                cardNeeds = needs
                cardAsleep = asleep
                cardLayer.contents = card(needs: needs, asleep: asleep)
            }
        } else {
            cardLayer.isHidden = true
            spriteLayer.isHidden = side == nil
            if let side {
                let current = animatedPose(now: now, asleep: asleep)
                let image = sprite(current)
                spriteLayer.contents = image
                let pixels = brathSprite(current).pixels
                let ink = inkBounds(pixels)
                let wingX = side == .left ? 0 : notch.width
                let x = wingX + BrathGeometry.wingWidth / 2 - ink.midX
                spriteLayer.frame = CGRect(x: x, y: 16 - ink.midY, width: CGFloat(pixels[0].count * 2), height: CGFloat(pixels.count * 2))
            }
        }
        if let event = glowEvent, let overlay = glowLayer {
            let elapsed = now - glowStart
            let duration: TimeInterval = event == .snap ? 0.4 : 1.8
            if elapsed >= duration { stopGlow() }
            else if let shape = surface.shape {
                let size = CGSize(width: surface.bounds.width + 16, height: surface.bounds.height + 16)
                overlay.frame = CGRect(origin: .zero, size: size)
                var translation = CGAffineTransform(translationX: 8, y: 8)
                let outline = shape.copy(using: &translation)!
                if reduceMotion {
                    if overlay.contents == nil { overlay.contents = glow?.render(event: event, shape: outline, size: size, progress: event == .snap ? 0.12 : 0.35) }
                    overlay.opacity = Float(min(1, elapsed / min(0.25, duration / 2)) * min(1, (duration - elapsed) / min(0.4, duration / 2)))
                } else {
                    overlay.opacity = 1
                    overlay.contents = glow?.render(event: event, shape: outline, size: size, progress: elapsed)
                }
            }
        }
        CATransaction.commit()
    }

    private func layoutForm(animated: Bool) {
        let previous = frame
        let target = Self.windowFrame(notch: notch, side: side, expanded: expanded)
        setFrame(target, display: false)
        BrathLog.logger.notice("window frame \(self.frame.minX, privacy: .public) \(self.frame.minY, privacy: .public) \(self.frame.width, privacy: .public) \(self.frame.height, privacy: .public)")
        let localNotch = CGRect(x: notch.minX - target.minX, y: 0, width: notch.width, height: notch.height)
        let path: CGPath
        if expanded { path = BrathGeometry.expandedPath(notch: localNotch) }
        else if side != nil { path = BrathGeometry.compactPath(notch: localNotch) }
        else { path = BrathGeometry.notchPath(notch: localNotch) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let clipped = path.intersection(CGPath(rect: surface.bounds, transform: nil))
        surface.shape = clipped
        surface.layer?.masksToBounds = true
        shapeLayer.frame = surface.bounds
        shapeLayer.path = clipped
        cardLayer.frame = surface.bounds
        cardLayer.contents = nil
        glowLayer?.contents = nil
        spriteLayer.isHidden = expanded || side == nil
        cardLayer.isHidden = !expanded
        CATransaction.commit()
        glowWindow?.setFrame(target.insetBy(dx: -8, dy: -8), display: false)
        lastFrame = -.infinity
        if animated && !reduceMotion && target != previous {
            let spring = CASpringAnimation(keyPath: "transform.scale.y")
            spring.fromValue = max(0.17, previous.height / target.height)
            spring.toValue = 1
            spring.mass = 1
            spring.stiffness = 240
            spring.damping = 24
            spring.duration = spring.settlingDuration
            if let root = surface.layer {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                let rootFrame = root.frame
                root.anchorPoint = CGPoint(x: 0.5, y: 0)
                root.frame = rootFrame
                CATransaction.commit()
            }
            surface.layer?.add(spring, forKey: "раскрытие")
        } else { surface.layer?.removeAnimation(forKey: "раскрытие") }
    }

    private func stopGlow() {
        if glowEvent != nil { BrathLog.logger.notice("glow stop") }
        if let glowWindow {
            removeChildWindow(glowWindow)
            glowWindow.orderOut(nil)
        }
        glowWindow = nil
        glowLayer?.removeFromSuperlayer()
        glowLayer = nil
        glow = nil
        glowEvent = nil
    }

    private func animatedPose(now: TimeInterval, asleep: Bool) -> BrathPose {
        let frame = Int(now * (asleep ? 2 : 10)) % 4
        switch pose {
        case .run: return reduceMotion ? .run(frame: 0) : .run(frame: frame)
        case .eat: return .eat(frame: reduceMotion ? 0 : frame)
        case .sleep: return .sleep(frame: reduceMotion ? 0 : frame)
        case .hop: return .hop(frame: reduceMotion ? 0 : frame)
        default: return pose
        }
    }

    private func sprite(_ pose: BrathPose) -> CGImage {
        let key = String(describing: pose)
        if let image = images[key] { return image }
        let image = render(brathSprite(pose), scale: 2)
        images[key] = image
        return image
    }

    private func inkBounds(_ pixels: [[Int]]) -> CGRect {
        pixels.enumerated().reduce(CGRect.null) { bounds, row in
            row.element.enumerated().reduce(bounds) { result, cell in
                cell.element < 0 ? result : result.union(CGRect(x: cell.offset * 2, y: row.offset * 2, width: 2, height: 2))
            }
        }
    }

    private func card(needs: BrathNeeds, asleep: Bool) -> CGImage? {
        let size = CGSize(width: 380, height: 188)
        let image = NSImage(size: size, flipped: true) { _ in
            let amber = NSColor(srgbRed: 0.96, green: 0.78, blue: 0.53, alpha: 1)
            let pale = NSColor(srgbRed: 0.93, green: 0.89, blue: 0.84, alpha: 1)
            let muted = NSColor(srgbRed: 0.75, green: 0.71, blue: 0.65, alpha: 1)
            func text(_ value: String, x: CGFloat, y: CGFloat, size: CGFloat, color: NSColor, weight: NSFont.Weight = .regular) {
                (value as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
            }
            let portrait = NSImage(cgImage: self.sprite(.portrait), size: CGSize(width: 80, height: 88))
            portrait.draw(in: CGRect(x: 26, y: 58, width: 80, height: 88), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none])
            text("Brath", x: 134, y: 40, size: 17, color: pale, weight: .semibold)
            let status = asleep ? "Спит · набирается сил" : (needs.fullness <= 1 || needs.mood <= 2 ? "Тихо сидит рядом" : "Всё хорошо · просто рядом")
            text(status, x: 134, y: 65, size: 12, color: muted)
            let rows: [([String], String, Int, CGFloat)] = [
                (["...##...", "..####..", ".###.##.", ".###.##.", ".##.###.", ".##.###.", "..####..", "...##..."], "Сытость", needs.fullness, 92),
                (["....##", "...##.", "..##..", ".#####", "...##.", "..##..", ".##...", ".#...."], "Бодрость", needs.energy, 118),
                ([".##.##.", "#######", "#######", ".#####.", "..###..", "...#..."], "Настроение", needs.mood, 144)
            ]
            for (icon, label, value, y) in rows {
                amber.setFill()
                for (row, line) in icon.enumerated() {
                    for (col, mark) in line.enumerated() where mark == "#" {
                        CGRect(x: 134 + CGFloat(16 - line.count * 2) / 2 + CGFloat(col * 2), y: y - 1 + CGFloat(16 - icon.count * 2) / 2 + CGFloat(row * 2), width: 2, height: 2).fill()
                    }
                }
                text(label, x: 158, y: y - 2, size: 13, color: pale, weight: .medium)
                let number = "\(value)/8" as NSString
                let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular), .foregroundColor: muted]
                number.draw(at: CGPoint(x: 334 - number.size(withAttributes: attributes).width, y: y - 1), withAttributes: attributes)
                for segment in 0..<8 {
                    (segment < value ? amber : NSColor(white: 0.4, alpha: 1)).setFill()
                    NSBezierPath(roundedRect: CGRect(x: 158 + CGFloat(segment) * 22.5, y: y + 16, width: 18.5, height: 4), xRadius: 2, yRadius: 2).fill()
                }
            }
            return true
        }
        var rect = CGRect(origin: .zero, size: size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}

@MainActor
private final class BrathSurface: NSView {
    var shape: CGPath?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(point), shape?.contains(point) == true else { return nil }
        return self
    }
}
