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
        case .pose(.hop): name = "pose hop"
        case .pose(.squint): name = "pose squint"
        case .pose(.idle): name = "pose idle"
        case .pose(.play(let kind, _)): name = "pose play \(kind)"
        case .pose(.lie): name = "pose lie"
        case .pose(.fallAsleep): name = "pose fallAsleep"
        case .pose(.sleep): name = "pose sleep"
        case .pose(.wake): name = "pose wake"
        case .glow(.eat): name = "glow eat"
        case .glow(.snap): name = "glow snap"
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
    private let shapeLayer = CAShapeLayer()
    private var glowLayer: CALayer?
    private var glowWindow: NSPanel?
    private var glow: BrathGlow?
    private var glowEvent: BrathGlowEvent?
    private var glowStart: TimeInterval = 0
    private var notch: CGRect
    private var side: BrathSide? = .right
    private var hiddenByHover = false
    private var lastHoverPoll: TimeInterval = -.infinity
    private var pose: BrathPose = .idle(frame: 0)
    private var poseStart: TimeInterval = 0
    private var lastFrame: TimeInterval = -.infinity
    private var images: [String: CGImage] = [:]
    public var onHover: ((Bool) -> Void)?
    public var reduceMotion = false {
        didSet {
            lastFrame = -.infinity
            glowLayer?.contents = nil
        }
    }

    public static func windowFrame(notch: CGRect, side: BrathSide?) -> CGRect {
        let local = CGRect(x: notch.minX, y: 0, width: notch.width, height: notch.height)
        var rect = local
        if let side {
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
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        surface.wantsLayer = true
        surface.layer?.isGeometryFlipped = true
        contentView = surface
        shapeLayer.fillColor = NSColor.black.cgColor
        surface.layer?.addSublayer(shapeLayer)
        spriteLayer.magnificationFilter = .nearest
        spriteLayer.minificationFilter = .nearest
        surface.layer?.addSublayer(spriteLayer)
        layoutForm()
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public func apply(_ cue: BrathCue, now: TimeInterval) {
        switch cue {
        case .pose(let value): pose = value; poseStart = now; lastFrame = -.infinity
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
        case .peek(let value):
            side = value
            hiddenByHover = false
            lastHoverPoll = -.infinity
            layoutForm()
        case .hideBehindNotch:
            stopGlow()
            hiddenByHover = true
            ignoresMouseEvents = true
            side = nil
            layoutForm()
        case .hide:
            hiddenByHover = false
            ignoresMouseEvents = true
            stopGlow()
            orderOut(nil)
        case .show: orderFrontRegardless()
        }
    }

    public func animate(now: TimeInterval) {
        guard isVisible && isOnActiveSpace else { stopGlow(); return }
        pollHover(location: NSEvent.mouseLocation, now: now)
        let rate = pose.animationRate
        guard !lastFrame.isFinite || Int(now * rate) != Int(lastFrame * rate) else { return }
        lastFrame = now
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spriteLayer.isHidden = side == nil
        if let side {
            let current = Self.animationPose(pose, elapsed: now - poseStart, reduceMotion: reduceMotion)
            let image = sprite(current)
            spriteLayer.contents = image
            spriteLayer.frame = Self.spriteFrame(pose, elapsed: now - poseStart, reduceMotion: reduceMotion, notchWidth: notch.width, side: side)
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

    private func layoutForm() {
        let target = Self.windowFrame(notch: notch, side: side)
        setFrame(target, display: false)
        BrathLog.logger.notice("window frame \(self.frame.minX, privacy: .public) \(self.frame.minY, privacy: .public) \(self.frame.width, privacy: .public) \(self.frame.height, privacy: .public)")
        let localNotch = CGRect(x: notch.minX - target.minX, y: 0, width: notch.width, height: notch.height)
        let path: CGPath
        if side != nil { path = BrathGeometry.compactPath(notch: localNotch) }
        else { path = BrathGeometry.notchPath(notch: localNotch) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let clipped = path.intersection(CGPath(rect: surface.bounds, transform: nil))
        surface.shape = clipped
        surface.layer?.masksToBounds = true
        shapeLayer.frame = surface.bounds
        shapeLayer.path = clipped
        glowLayer?.contents = nil
        spriteLayer.isHidden = side == nil
        CATransaction.commit()
        glowWindow?.setFrame(target.insetBy(dx: -8, dy: -8), display: false)
        lastFrame = -.infinity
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

    public static func containsWing(location: CGPoint, notch: CGRect) -> Bool {
        CGRect(x: notch.maxX, y: notch.maxY - 32, width: BrathGeometry.wingWidth, height: 32).contains(location)
    }

    public func pollHover(location: CGPoint, now: TimeInterval, force: Bool = false) {
        guard now.isFinite, side != nil || hiddenByHover else { return }
        if hiddenByHover && !force && now - lastHoverPoll < 0.25 { return }
        lastHoverPoll = now
        let inside = Self.containsWing(location: location, notch: notch)
        ignoresMouseEvents = hiddenByHover || !inside
        onHover?(inside)
    }

    public static func spriteFrame(_ pose: BrathPose, elapsed: TimeInterval, reduceMotion: Bool, notchWidth: CGFloat, side: BrathSide) -> CGRect {
        let current = animationPose(pose, elapsed: elapsed, reduceMotion: reduceMotion)
        let pixels = brathSprite(current).pixels
        let ink = inkBounds(pixels)
        let wingX = side == .left ? 0 : notchWidth
        let offset = BrathGeometry.spriteOffsetTowardNotch * (side == .left ? 1 : -1)
        let travel = spriteTravel(pose, elapsed: elapsed, reduceMotion: reduceMotion)
        let x = wingX + BrathGeometry.wingWidth / 2 + offset - ink.midX + travel
        return CGRect(x: x, y: 16 - ink.midY, width: CGFloat(pixels[0].count * 2), height: CGFloat(pixels.count * 2))
    }

    public static func spriteTravel(_ pose: BrathPose, elapsed: TimeInterval, reduceMotion: Bool) -> CGFloat {
        guard case .run = pose, !reduceMotion, elapsed.isFinite else { return 0 }
        let phase = Int(max(0, elapsed).truncatingRemainder(dividingBy: 1.6) * 2.5)
        return [CGFloat(0), -1, -2, -1][min(3, phase)]
    }

    public static func animationPose(_ pose: BrathPose, elapsed: TimeInterval, reduceMotion: Bool) -> BrathPose {
        pose.animated(elapsed: elapsed, reduceMotion: reduceMotion)
    }

    private func sprite(_ pose: BrathPose) -> CGImage {
        let key = String(describing: pose)
        if let image = images[key] { return image }
        let image = render(brathSprite(pose), scale: 2)
        images[key] = image
        return image
    }

    private static func inkBounds(_ pixels: [[Int]]) -> CGRect {
        pixels.enumerated().reduce(CGRect.null) { bounds, row in
            row.element.enumerated().reduce(bounds) { result, cell in
                cell.element < 0 ? result : result.union(CGRect(x: cell.offset * 2, y: row.offset * 2, width: 2, height: 2))
            }
        }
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
