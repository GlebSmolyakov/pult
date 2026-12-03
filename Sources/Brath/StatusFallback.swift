import AppKit
import BrathArt

@MainActor
public final class StatusFallback {
    private var item: NSStatusItem?
    private var pose: BrathPose = .idle(frame: 0)
    private var poseStart: TimeInterval = 0
    private var images: [String: NSImage] = [:]
    private var lastFrame: TimeInterval = -.infinity
    public var reduceMotion = false {
        didSet { lastFrame = -.infinity }
    }

    public init() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.isVisible = false
        self.item = item
        item.button?.image = Self.icon(pose: pose)
        item.button?.imageScaling = .scaleProportionallyDown
        item.button?.toolTip = "Brath"
        item.button?.setAccessibilityLabel("Brath")
    }

    public static func icon(pose: BrathPose) -> NSImage {
        let image = render(brathSprite(pose), scale: 2)
        let scale = 18 / CGFloat(max(image.width, image.height))
        return NSImage(cgImage: image, size: CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale))
    }

    public func apply(_ cue: BrathCue, now: TimeInterval) {
        switch cue {
        case .pose(let pose): self.pose = pose; poseStart = now; lastFrame = -.infinity
        case .hide: item?.isVisible = false
        case .show: item?.isVisible = true; lastFrame = -.infinity
        case .glow, .peek, .hideBehindNotch: break
        }
    }

    public func animate(now: TimeInterval) {
        guard let item, item.isVisible else { return }
        let rate = pose.animationRate
        guard !lastFrame.isFinite || Int(now * rate) != Int(lastFrame * rate) else { return }
        lastFrame = now
        let current = Self.animationPose(pose, elapsed: now - poseStart, reduceMotion: reduceMotion)
        let key = String(describing: current)
        if images[key] == nil { images[key] = Self.icon(pose: current) }
        item.button?.image = images[key]
    }

    public static func animationPose(_ pose: BrathPose, elapsed: TimeInterval, reduceMotion: Bool) -> BrathPose {
        pose.animated(elapsed: elapsed, reduceMotion: reduceMotion)
    }

    public func shutdown() {
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }
}
