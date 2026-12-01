import AppKit
import QuartzCore
import RexLightsCore

/// The capsule with one light per agent and an optional caption. Click a light
/// to jump to the agent, drag anywhere to move the bar, right-click for settings.
final class LightBarView: NSView {
    struct Item {
        var agent: Agent
        var signal: Signal
    }

    /// What the pointer is over.
    enum HoverTarget: Equatable {
        case light(agentID: String)
        case caption
        /// Padding and gaps: keeps whatever was shown, so moving from a light
        /// down to its preview doesn't switch the preview away.
        case none
    }

    var onSelect: ((Agent) -> Void)?
    var onClickBackground: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    var onHoverTarget: ((HoverTarget) -> Void)?
    var menuProvider: (() -> NSMenu)?
    /// Called with true just before the right-click menu opens, false once it closes.
    var onContextMenu: ((Bool) -> Void)?

    private let effect = NSVisualEffectView()
    private let ledHost = NSView()
    private let placeholder = LEDLayer()
    private let caption = CaptionLayer()
    private var leds: [String: LEDLayer] = [:]
    private var separators: [CALayer] = []
    private var hitAreas: [(rect: NSRect, agent: Agent)] = []
    private var captionMinX: CGFloat?
    private var hoverTarget: HoverTarget = .none

    private var mouseDownPoint: NSPoint?
    private var didDrag = false

    /// The capsule's frame in this view, for anchoring the popover.
    private(set) var capsuleFrame: NSRect = .zero

    var captionCycleDuration: TimeInterval { caption.cycleDuration }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.appearance = NSAppearance(named: .vibrantDark)
        effect.wantsLayer = true
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        addSubview(effect)

        ledHost.wantsLayer = true
        ledHost.layer?.masksToBounds = false
        addSubview(ledHost)

        placeholder.apply(signal: .resting, state: .idle, progress: nil)
        ledHost.layer?.addSublayer(placeholder)
        ledHost.layer?.addSublayer(caption)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: Layout

    /// The window size the given items need.
    static func preferredSize(for items: [Item], layout: BarLayout) -> NSSize {
        let m = layout.metrics
        return NSSize(
            width: capsuleWidth(for: items, layout: layout) + m.glowPad * 2,
            height: m.capsuleHeight + m.glowPad * 2
        )
    }

    private static func lightsWidth(for items: [Item], layout: BarLayout) -> CGFloat {
        guard !items.isEmpty else { return layout.metrics.ledHeight } // the placeholder dot
        var width = layout.ledLength(count: items.count) * CGFloat(items.count)
        for (i, item) in items.enumerated().dropFirst() {
            width += layout.gap(sameSession: item.agent.sessionID == items[i - 1].agent.sessionID)
        }
        return width
    }

    private static func capsuleWidth(for items: [Item], layout: BarLayout) -> CGFloat {
        let m = layout.metrics
        var width = m.hPad * 2 + lightsWidth(for: items, layout: layout)
        if layout.caption { width += m.captionGap + layout.captionWidth * layout.scale }
        return max(width, m.capsuleHeight + 10 * layout.scale)
    }

    func update(items: [Item], offline: Bool, layout: BarLayout, caption captionText: NSAttributedString?) {
        let m = layout.metrics
        let capsule = NSRect(
            x: m.glowPad,
            y: m.glowPad,
            width: Self.capsuleWidth(for: items, layout: layout),
            height: m.capsuleHeight
        )
        capsuleFrame = capsule
        effect.frame = capsule
        effect.layer?.cornerRadius = m.capsuleHeight / 2
        ledHost.frame = bounds
        effect.layer?.borderColor = offline
            ? NSColor(srgbRed: 1, green: 0.27, blue: 0.23, alpha: 0.6).cgColor
            : NSColor(white: 1, alpha: 0.14).cgColor

        let ledLength = layout.ledLength(count: items.count)
        let y = capsule.midY - m.ledHeight / 2
        var x = capsule.minX + m.hPad
        var seen = Set<String>()
        var newHitAreas: [(NSRect, Agent)] = []
        var separatorXs: [CGFloat] = []

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.25)

        for (i, item) in items.enumerated() {
            if i > 0 {
                let sameSession = item.agent.sessionID == items[i - 1].agent.sessionID
                let gap = layout.gap(sameSession: sameSession)
                if !sameSession && layout.separators { separatorXs.append(x + gap / 2) }
                x += gap
            }
            let frame = NSRect(x: x, y: y, width: ledLength, height: m.ledHeight)
            let led: LEDLayer
            if let existing = leds[item.agent.id] {
                led = existing
            } else {
                led = LEDLayer()
                led.contentsScale = window?.backingScaleFactor ?? 2
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                led.frame = frame
                CATransaction.commit()
                ledHost.layer?.addSublayer(led)
                leds[item.agent.id] = led
            }
            led.frame = frame
            led.shadowRadius = m.glowRadius
            led.apply(signal: item.signal, state: item.agent.state, progress: item.agent.progress)
            seen.insert(item.agent.id)
            // Generous hit area: the full capsule height and half of each gap.
            newHitAreas.append((
                NSRect(x: x - m.hitSlop, y: capsule.minY, width: ledLength + m.hitSlop * 2, height: capsule.height),
                item.agent
            ))
            x += ledLength
        }

        for (id, led) in leds where !seen.contains(id) {
            led.removeFromSuperlayer()
            leds[id] = nil
        }

        // Session separators.
        while separators.count < separatorXs.count {
            let line = CALayer()
            line.backgroundColor = NSColor(white: 1, alpha: 0.18).cgColor
            ledHost.layer?.addSublayer(line)
            separators.append(line)
        }
        while separators.count > separatorXs.count {
            separators.removeLast().removeFromSuperlayer()
        }
        for (line, sx) in zip(separators, separatorXs) {
            let height = (m.capsuleHeight * 0.55).rounded()
            line.frame = NSRect(x: sx - 0.5, y: capsule.midY - height / 2, width: 1, height: height)
        }

        // A small dim dot when there is nothing to show.
        placeholder.isHidden = !items.isEmpty
        if items.isEmpty {
            placeholder.frame = NSRect(x: x, y: capsule.midY - m.ledHeight / 2, width: m.ledHeight, height: m.ledHeight)
            placeholder.apply(signal: .resting, state: offline ? .error : .idle, progress: nil)
            x += m.ledHeight
        }

        CATransaction.commit()

        // Caption, right of the lights.
        captionMinX = layout.caption ? x + m.captionGap / 2 : nil
        caption.isHidden = !layout.caption
        if layout.caption, let captionText {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            caption.setScale(window?.backingScaleFactor ?? 2)
            caption.zoom = layout.scale
            caption.frame = NSRect(
                x: x + m.captionGap,
                y: capsule.minY,
                width: layout.captionWidth * layout.scale,
                height: capsule.height
            )
            CATransaction.commit()
            caption.show(captionText)
        }

        hitAreas = newHitAreas
    }

    // MARK: Mouse

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        updateHoverTarget(event)
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        hoverTarget = .none
        onHover?(false)
    }

    override func mouseMoved(with event: NSEvent) { updateHoverTarget(event) }

    private func updateHoverTarget(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let target: HoverTarget
        if let hit = hitAreas.first(where: { $0.rect.contains(point) }) {
            target = .light(agentID: hit.agent.id)
        } else if let captionMinX, point.x >= captionMinX, capsuleFrame.contains(point) {
            target = .caption
        } else {
            target = .none
        }
        guard target != hoverTarget else { return }
        hoverTarget = target
        onHoverTarget?(target)
    }

    /// The light's area, for pointing a popover at it.
    func lightRect(for agentID: String) -> NSRect? {
        hitAreas.first { $0.agent.id == agentID }?.rect
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = event.locationInWindow
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint, !didDrag else { return }
        let p = event.locationInWindow
        if hypot(p.x - start.x, p.y - start.y) > 3 {
            didDrag = true
            window?.performDrag(with: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseDownPoint = nil }
        guard !didDrag else { return }
        let point = convert(event.locationInWindow, from: nil)
        if let hit = hitAreas.first(where: { $0.rect.contains(point) }) {
            onSelect?(hit.agent)
        } else {
            onClickBackground?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = menuProvider?() else { return }
        onContextMenu?(true)
        NSMenu.popUpContextMenu(menu, with: event, for: self)   // returns when the menu closes
        onContextMenu?(false)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        leds.values.forEach { $0.contentsScale = scale }
        placeholder.contentsScale = scale
        caption.setScale(scale)
    }
}
