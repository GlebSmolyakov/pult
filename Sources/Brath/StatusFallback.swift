import AppKit
import QuartzCore
import BrathArt
import BrathCore

@MainActor
public final class StatusFallback: NSObject, NSPopoverDelegate {
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private let cardLayer = CALayer()
    private var pose: BrathPose = .run(frame: 0)
    private var images: [String: NSImage] = [:]
    private var lastFrame: TimeInterval = -.infinity
    private var cardNeeds: BrathNeeds?
    private var cardAsleep = false
    public var onToggle: (() -> Void)?
    public var onCardClosed: (() -> Void)?
    public var isExpanded: Bool { popover.isShown }
    public var reduceMotion = false {
        didSet {
            popover.animates = !reduceMotion
            lastFrame = -.infinity
        }
    }

    public override init() {
        super.init()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.isVisible = false
        self.item = item
        item.button?.image = Self.icon(pose: pose)
        item.button?.imageScaling = .scaleProportionallyDown
        item.button?.toolTip = "Brath"
        item.button?.setAccessibilityLabel("Brath")
        item.button?.target = self
        item.button?.action = #selector(toggleCard)
        let controller = NSViewController()
        let view = NSView(frame: CGRect(origin: .zero, size: BrathCard.size))
        view.wantsLayer = true
        view.layer?.isGeometryFlipped = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        cardLayer.frame = view.bounds
        view.layer?.addSublayer(cardLayer)
        controller.view = view
        popover.contentViewController = controller
        popover.contentSize = BrathCard.size
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.delegate = self
    }

    public static func icon(pose: BrathPose) -> NSImage {
        let image = render(brathSprite(pose), scale: 2)
        let scale = 18 / CGFloat(max(image.width, image.height))
        return NSImage(cgImage: image, size: CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale))
    }

    public func apply(_ cue: BrathCue, now: TimeInterval) {
        switch cue {
        case .pose(let pose): self.pose = pose; lastFrame = -.infinity
        case .expand:
            guard let item, item.isVisible, let button = item.button, !popover.isShown else { return }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        case .collapse: closeCard()
        case .hide: closeCard(); item?.isVisible = false
        case .show: item?.isVisible = true; lastFrame = -.infinity
        case .glow, .peek, .hideBehindNotch: break
        }
    }

    public func animate(now: TimeInterval, needs: BrathNeeds, asleep: Bool) {
        guard let item, item.isVisible else { return }
        let rate: Double = asleep ? 2 : 10
        guard !lastFrame.isFinite || Int(now * rate) != Int(lastFrame * rate) else { return }
        lastFrame = now
        let frame = reduceMotion ? 0 : Int(now * rate) % 4
        let current: BrathPose
        if asleep { current = .sleep(frame: frame) }
        else {
            switch pose {
            case .run: current = needs.fullness <= 1 || needs.mood <= 2 ? .sad : .run(frame: frame)
            case .eat: current = .eat(frame: frame)
            case .hop: current = .hop(frame: frame)
            default: current = pose
            }
        }
        let key = String(describing: current)
        if images[key] == nil { images[key] = Self.icon(pose: current) }
        item.button?.image = images[key]
        if cardNeeds != needs || cardAsleep != asleep || cardLayer.contents == nil {
            cardNeeds = needs
            cardAsleep = asleep
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cardLayer.contents = BrathCard.image(needs: needs, asleep: asleep)
            CATransaction.commit()
        }
    }

    public func popoverDidClose(_ notification: Notification) {
        onCardClosed?()
    }

    public func shutdown() {
        onToggle = nil
        onCardClosed = nil
        closeCard()
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    private func closeCard() {
        let animates = popover.animates
        popover.animates = false
        popover.close()
        popover.animates = animates
    }

    @objc private func toggleCard() {
        onToggle?()
    }
}
