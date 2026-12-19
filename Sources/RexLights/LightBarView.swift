import AppKit
import QuartzCore
import RexLightsCore

/// The capsule with one light per agent, an optional caption and an optional
/// button that opens every agent's screen. Click a light to jump to the
/// agent, drag anywhere to move the bar, right-click for settings.
final class LightBarView: NSView, NSViewToolTipOwner {
    struct Item {
        var agent: Agent
        var signal: Signal
    }

    /// What the pointer is over.
    enum HoverTarget: Equatable {
        case light(agentID: String)
        case caption
        /// The overview button.
        case overviewButton
        /// The button that shows or hides the caption.
        case captionToggle
        /// Padding and gaps: keeps whatever was shown, so moving from a light
        /// down to its preview doesn't switch the preview away.
        case none
    }

    var onSelect: ((Agent) -> Void)?
    var onClickBackground: (() -> Void)?
    var onOverview: (() -> Void)?
    var onToggleCaption: (() -> Void)?
    /// The overview button's tooltip.
    var overviewHint = ""
    /// The caption toggle's tooltip ("Show captions" or "Hide captions").
    var captionHint = ""
    var onHover: ((Bool) -> Void)?
    var onHoverTarget: ((HoverTarget) -> Void)?
    var onDragEnd: (() -> Void)?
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
    private let buttonDivider = CALayer()
    private let buttonBack = CALayer()
    private let buttonIcon = CAShapeLayer()
    /// Where a click opens the overview: from the divider to the capsule's end.
    private var buttonHitRect: NSRect?
    private let toggleBack = CALayer()
    private let toggleIcon = CAShapeLayer()
    private var toggleHitRect: NSRect?
    /// The pointer is somewhere on the bar: the caption toggle shows.
    private var barHovered = false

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

        buttonDivider.backgroundColor = NSColor(white: 1, alpha: 0.18).cgColor
        buttonIcon.fillColor = NSColor.white.cgColor
        for layer in [buttonDivider, buttonBack, buttonIcon] {
            layer.isHidden = true
            ledHost.layer?.addSublayer(layer)
        }
        applyButtonHighlight(animated: false)

        toggleIcon.fillColor = nil
        toggleIcon.strokeColor = NSColor.white.cgColor
        toggleIcon.lineCap = .round
        toggleIcon.lineJoin = .round
        for layer in [toggleBack, toggleIcon] {
            layer.isHidden = true
            ledHost.layer?.addSublayer(layer)
        }
        applyToggleVisibility(animated: false)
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
            width += layout.gap(sameSession: item.agent.sessionKey == items[i - 1].agent.sessionKey)
        }
        return width
    }

    private static func capsuleWidth(for items: [Item], layout: BarLayout) -> CGFloat {
        let m = layout.metrics
        var width = m.hPad * 2 + lightsWidth(for: items, layout: layout)
        if layout.captionToggle { width += m.toggleGap + m.toggleSize }
        if layout.caption { width += m.captionGap + layout.captionWidth * layout.scale }
        // The button takes the right padding's place.
        if layout.overviewButton { width += m.buttonGap + m.buttonSize + m.buttonInset - m.hPad }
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
                let sameSession = item.agent.sessionKey == items[i - 1].agent.sessionKey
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

        removeAllToolTips()
        x = layoutToggle(after: x, in: capsule, layout: layout)

        // Caption, right of the lights (and the toggle).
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

        layoutButton(in: capsule, layout: layout)
        hitAreas = newHitAreas
    }

    // MARK: Overview button

    /// The pointer is on the overview button or the caption toggle, which
    /// have tooltips instead of the popover.
    var pointerOnButton: Bool { hoverTarget == .overviewButton || hoverTarget == .captionToggle }

    private func layoutButton(in capsule: NSRect, layout: BarLayout) {
        let m = layout.metrics
        let shown = layout.overviewButton
        for layer in [buttonDivider, buttonBack, buttonIcon] { layer.isHidden = !shown }
        guard shown else {
            buttonHitRect = nil
            return
        }
        let size = m.buttonSize
        let circle = NSRect(x: capsule.maxX - m.buttonInset - size, y: capsule.midY - size / 2, width: size, height: size)
        let dividerX = (circle.minX - m.buttonGap / 2).rounded()
        let dividerHeight = (m.capsuleHeight * 0.55).rounded()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        buttonDivider.frame = NSRect(x: dividerX - 0.5, y: capsule.midY - dividerHeight / 2, width: 1, height: dividerHeight)
        buttonBack.frame = circle
        buttonBack.cornerRadius = size / 2
        buttonIcon.frame = circle
        buttonIcon.path = Self.gridPath(side: (size * 0.62).rounded(), in: CGRect(origin: .zero, size: circle.size))
        let scale = window?.backingScaleFactor ?? 2
        [buttonDivider, buttonBack, buttonIcon].forEach { $0.contentsScale = scale }
        CATransaction.commit()

        let hit = NSRect(x: dividerX, y: capsule.minY, width: capsule.maxX - dividerX, height: capsule.height)
        buttonHitRect = hit
        addToolTip(hit, owner: self, userData: nil)
    }

    /// Four rounded squares, two by two, centred in `bounds`.
    private static func gridPath(side: CGFloat, in bounds: CGRect) -> CGPath {
        let gap = max(1, (side * 0.2).rounded())
        let cell = (side - gap) / 2
        let origin = CGPoint(x: bounds.midX - side / 2, y: bounds.midY - side / 2)
        let path = CGMutablePath()
        for row in 0..<2 {
            for column in 0..<2 {
                let rect = CGRect(
                    x: origin.x + CGFloat(column) * (cell + gap),
                    y: origin.y + CGFloat(row) * (cell + gap),
                    width: cell, height: cell
                )
                path.addRoundedRect(in: rect, cornerWidth: cell * 0.28, cornerHeight: cell * 0.28)
            }
        }
        return path
    }

    /// Dim until the pointer is on it, like a control that stays out of the
    /// lights' way.
    private func applyButtonHighlight(animated: Bool) {
        let on = hoverTarget == .overviewButton
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.12 : 0)
        CATransaction.setDisableActions(!animated)
        buttonIcon.opacity = on ? 1 : 0.5
        buttonBack.backgroundColor = NSColor(white: 1, alpha: on ? 0.18 : 0).cgColor
        CATransaction.commit()
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        if let toggleHitRect, toggleHitRect.contains(point) { return captionHint }
        return overviewHint
    }

    // MARK: Caption toggle

    /// Lays out the toggle right after the lights, ending at the returned x.
    /// It points right (show) while the caption is hidden, left (hide) while
    /// it shows, and stays put either way.
    private func layoutToggle(after x: CGFloat, in capsule: NSRect, layout: BarLayout) -> CGFloat {
        let m = layout.metrics
        for layer in [toggleBack, toggleIcon] { layer.isHidden = !layout.captionToggle }
        guard layout.captionToggle else {
            toggleHitRect = nil
            return x
        }
        let size = m.toggleSize
        let circle = NSRect(x: x + m.toggleGap, y: capsule.midY - size / 2, width: size, height: size)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        toggleBack.frame = circle
        toggleBack.cornerRadius = size / 2
        toggleIcon.frame = circle
        toggleIcon.lineWidth = max(1.4, 1.7 * layout.scale)
        let arm = size * 0.2
        let path = CGMutablePath()
        let mid = CGPoint(x: size / 2, y: size / 2)
        if layout.caption {
            // ‹ : hide
            path.move(to: CGPoint(x: mid.x + arm * 0.5, y: mid.y + arm))
            path.addLine(to: CGPoint(x: mid.x - arm * 0.5, y: mid.y))
            path.addLine(to: CGPoint(x: mid.x + arm * 0.5, y: mid.y - arm))
        } else {
            // › : show
            path.move(to: CGPoint(x: mid.x - arm * 0.5, y: mid.y + arm))
            path.addLine(to: CGPoint(x: mid.x + arm * 0.5, y: mid.y))
            path.addLine(to: CGPoint(x: mid.x - arm * 0.5, y: mid.y - arm))
        }
        toggleIcon.path = path
        let scale = window?.backingScaleFactor ?? 2
        [toggleBack, toggleIcon].forEach { $0.contentsScale = scale }
        CATransaction.commit()

        let hit = NSRect(x: x + m.toggleGap / 2, y: capsule.minY, width: size + m.toggleGap, height: capsule.height)
        toggleHitRect = hit
        addToolTip(hit, owner: self, userData: nil)
        return x + m.toggleGap + size
    }

    /// Hidden until the pointer is on the bar; brighter on the toggle itself.
    private func applyToggleVisibility(animated: Bool) {
        let on = hoverTarget == .captionToggle
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.15 : 0)
        CATransaction.setDisableActions(!animated)
        toggleIcon.opacity = on ? 1 : (barHovered ? 0.6 : 0)
        toggleBack.backgroundColor = NSColor(white: 1, alpha: on ? 0.18 : 0).cgColor
        CATransaction.commit()
    }

    /// Draws the bar as if the pointer were on it (preview renders).
    func revealControlsForPreview() {
        barHovered = true
        applyToggleVisibility(animated: false)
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
        barHovered = true
        updateHoverTarget(event)
        applyToggleVisibility(animated: true)
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        barHovered = false
        hoverTarget = .none
        applyButtonHighlight(animated: true)
        applyToggleVisibility(animated: true)
        onHover?(false)
    }

    override func mouseMoved(with event: NSEvent) { updateHoverTarget(event) }

    private func updateHoverTarget(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let target: HoverTarget
        if let buttonHitRect, buttonHitRect.contains(point) {
            target = .overviewButton
        } else if let toggleHitRect, toggleHitRect.contains(point) {
            target = .captionToggle
        } else if let hit = hitAreas.first(where: { $0.rect.contains(point) }) {
            target = .light(agentID: hit.agent.id)
        } else if let captionMinX, point.x >= captionMinX, capsuleFrame.contains(point) {
            target = .caption
        } else {
            target = .none
        }
        guard target != hoverTarget else { return }
        let was = hoverTarget
        hoverTarget = target
        if was == .overviewButton || target == .overviewButton { applyButtonHighlight(animated: true) }
        if was == .captionToggle || target == .captionToggle { applyToggleVisibility(animated: true) }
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
            onDragEnd?()
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseDownPoint = nil }
        guard !didDrag else { return }
        let point = convert(event.locationInWindow, from: nil)
        if let buttonHitRect, buttonHitRect.contains(point) {
            onOverview?()
        } else if let toggleHitRect, toggleHitRect.contains(point) {
            onToggleCaption?()
        } else if let hit = hitAreas.first(where: { $0.rect.contains(point) }) {
            onSelect?(hit.agent)
        } else {
            onClickBackground?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = menuProvider?() else { return }
        onContextMenu?(true)
        FloatingPanel.popUpContextMenu(menu, with: event, for: self)   // returns when the menu closes
        onContextMenu?(false)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        leds.values.forEach { $0.contentsScale = scale }
        placeholder.contentsScale = scale
        [buttonDivider, buttonBack, buttonIcon, toggleBack, toggleIcon].forEach { $0.contentsScale = scale }
        caption.setScale(scale)
    }
}
