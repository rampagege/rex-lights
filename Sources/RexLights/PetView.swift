import AppKit
import QuartzCore
import RexLightsCore

/// The pet's mood, from the most urgent agent.
enum PetMood: Equatable {
    case sleeping   // nothing going on
    case working
    case needsYou(count: Int)
    case failed
    case happy      // something just finished
    case offline

    init(signal: Signal?, needsYouCount: Int, offline: Bool) {
        if offline { self = .offline; return }
        switch signal {
        case .needsYou?: self = .needsYou(count: needsYouCount)
        case .failed?: self = .failed
        case .working?: self = .working
        case .finished?: self = .happy
        case .resting?, nil: self = .sleeping
        }
    }

    var key: PetMoodKey {
        switch self {
        case .sleeping: return .sleeping
        case .working: return .working
        case .needsYou: return .needsYou
        case .failed: return .failed
        case .happy: return .happy
        case .offline: return .offline
        }
    }

    var color: NSColor {
        switch self {
        case .needsYou: return Palette.nsColor(.needsYou)
        case .failed: return Palette.nsColor(.failed)
        case .working: return Palette.nsColor(.working)
        case .happy: return Palette.nsColor(.finished)
        case .sleeping: return NSColor(srgbRed: 0.70, green: 0.72, blue: 0.80, alpha: 1)
        case .offline: return NSColor(srgbRed: 0.50, green: 0.50, blue: 0.54, alpha: 1)
        }
    }
}

/// The desktop pet. Either "灯团", a glowing blob drawn with shape layers, or
/// a pet pack's frames (`skin`). Every motion is a Core Animation loop, and the
/// whole pet sits in `stage` so it can be scaled.
final class PetView: NSView {
    static let blobSize = NSSize(width: 88, height: 84)
    private static let blobRect = NSRect(x: 24, y: 12, width: 40, height: 34)

    var onClick: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    var menuProvider: (() -> NSMenu)?
    /// Called with true just before the right-click menu opens, false once it closes.
    var onContextMenu: ((Bool) -> Void)?

    private let stage = CALayer()       // everything, scaled by `scale`
    private let groundShadow = CAShapeLayer()
    private let jump = CALayer()        // translation: hops and bobs
    private let squash = CALayer()      // scale: breathing and squash
    private let body = CAShapeLayer()
    private let skinLayer = CALayer()   // a pack's frames, replacing the blob
    private let shine = CAShapeLayer()
    private let eyes = CALayer()        // glance and blink
    private let leftEye = CAShapeLayer()
    private let rightEye = CAShapeLayer()
    private let mouth = CAShapeLayer()
    private let accessory = CATextLayer()
    private let badge = CATextLayer()

    private var mood: PetMood?
    private var mouseDownPoint: NSPoint?
    private var didDrag = false

    private(set) var skin: PetSkin?
    private(set) var scale: CGFloat = 1
    /// Unscaled size and body rect (stage coordinates, y up).
    private var baseSize = PetView.blobSize
    private var bodyRect = PetView.blobRect

    /// The view size for the current skin and scale.
    var preferredSize: NSSize { NSSize(width: baseSize.width * scale, height: baseSize.height * scale) }

    /// The body's frame in view coordinates, for clicks and anchoring the popover.
    var bodyFrame: NSRect {
        let inset: CGFloat = skin == nil ? -4 : 0
        let r = bodyRect.insetBy(dx: inset, dy: inset)
        return NSRect(x: r.minX * scale, y: r.minY * scale, width: r.width * scale, height: r.height * scale)
    }

    /// Room around a skin for hops above it and the badge beside it.
    static func skinSize(_ side: CGFloat) -> NSSize {
        NSSize(width: side + 28, height: side + 10 + side * 0.2 + 8)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        build()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func build() {
        guard let host = layer else { return }
        stage.anchorPoint = .zero
        stage.position = .zero
        stage.bounds = CGRect(origin: .zero, size: baseSize)
        host.addSublayer(stage)
        let root = stage

        groundShadow.path = CGPath(ellipseIn: CGRect(x: bodyRect.minX + 6, y: bodyRect.minY - 5, width: bodyRect.width - 12, height: 6), transform: nil)
        groundShadow.fillColor = NSColor(white: 0, alpha: 0.22).cgColor
        root.addSublayer(groundShadow)

        jump.frame = bodyRect
        root.addSublayer(jump)

        squash.frame = jump.bounds
        squash.anchorPoint = CGPoint(x: 0.5, y: 0)
        squash.position = CGPoint(x: jump.bounds.midX, y: 0)
        jump.addSublayer(squash)

        let local = squash.bounds
        body.path = CGPath(roundedRect: local, cornerWidth: 16, cornerHeight: 15, transform: nil)
        body.shadowOffset = .zero
        body.shadowRadius = 9
        body.shadowOpacity = 0.7
        squash.addSublayer(body)

        skinLayer.contentsGravity = .resizeAspect
        skinLayer.isHidden = true
        squash.addSublayer(skinLayer)

        shine.path = CGPath(ellipseIn: CGRect(x: 7, y: local.height - 13, width: 12, height: 7), transform: nil)
        shine.fillColor = NSColor(white: 1, alpha: 0.45).cgColor
        squash.addSublayer(shine)

        eyes.frame = CGRect(x: 0, y: 14, width: local.width, height: 12)
        squash.addSublayer(eyes)
        for eye in [leftEye, rightEye] {
            eye.lineCap = .round
            eye.lineJoin = .round
            eyes.addSublayer(eye)
        }
        leftEye.frame = CGRect(x: 10, y: 0, width: 8, height: 12)
        rightEye.frame = CGRect(x: local.width - 18, y: 0, width: 8, height: 12)

        mouth.frame = CGRect(x: local.width / 2 - 5, y: 6, width: 10, height: 6)
        mouth.lineCap = .round
        mouth.lineWidth = 1.6
        mouth.fillColor = nil
        mouth.strokeColor = NSColor(white: 0.1, alpha: 0.85).cgColor
        squash.addSublayer(mouth)

        accessory.frame = CGRect(x: bodyRect.maxX - 6, y: bodyRect.maxY - 2, width: 22, height: 22)
        accessory.alignmentMode = .center
        accessory.fontSize = 15
        accessory.font = NSFont.systemFont(ofSize: 15, weight: .heavy)
        root.addSublayer(accessory)

        badge.frame = CGRect(x: bodyRect.minX - 10, y: bodyRect.maxY - 6, width: 16, height: 16)
        badge.cornerRadius = 8
        badge.alignmentMode = .center
        badge.fontSize = 10
        badge.font = NSFont.systemFont(ofSize: 10, weight: .bold)
        badge.foregroundColor = NSColor.black.cgColor
        badge.backgroundColor = Palette.nsColor(.needsYou).cgColor
        root.addSublayer(badge)

        apply(.sleeping)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateTextScale()
    }

    private func updateTextScale() {
        let pixels = (window?.backingScaleFactor ?? 2) * scale
        accessory.contentsScale = pixels
        badge.contentsScale = pixels
    }

    // MARK: Skin

    /// Switches between the blob (`nil`) and a pack, and sets the scale.
    /// Resize the view to `preferredSize` afterwards.
    func configure(skin newSkin: PetSkin?, scale newScale: CGFloat) {
        skin = newSkin
        scale = newScale
        if let newSkin {
            let side = newSkin.size
            baseSize = Self.skinSize(side)
            bodyRect = NSRect(x: 14, y: 10, width: side, height: side)
        } else {
            baseSize = Self.blobSize
            bodyRect = Self.blobRect
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.bounds = CGRect(origin: .zero, size: baseSize)
        stage.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))

        jump.frame = bodyRect
        squash.bounds = jump.bounds
        squash.position = CGPoint(x: jump.bounds.midX, y: 0)
        skinLayer.frame = squash.bounds
        let blob = newSkin == nil
        for l in [body, shine, eyes, mouth, accessory] as [CALayer] { l.isHidden = !blob }
        skinLayer.isHidden = blob
        skinLayer.contents = nil

        let shadowWidth = blob ? bodyRect.width - 12 : bodyRect.width * 0.55
        groundShadow.path = CGPath(
            ellipseIn: CGRect(x: bodyRect.midX - shadowWidth / 2, y: bodyRect.minY - 5, width: shadowWidth, height: blob ? 6 : 7),
            transform: nil
        )
        badge.frame = blob
            ? CGRect(x: bodyRect.minX - 10, y: bodyRect.maxY - 6, width: 16, height: 16)
            : CGRect(x: bodyRect.minX - 8, y: bodyRect.maxY - 12, width: 16, height: 16)
        CATransaction.commit()

        updateTextScale()
        updateTrackingAreas()
        let current = mood ?? .sleeping
        mood = nil
        apply(current)
    }

    // MARK: Mood

    func apply(_ newMood: PetMood) {
        guard newMood != mood else { return }
        let changedKind = !sameKind(newMood, mood)
        mood = newMood

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if skin == nil {
            let color = newMood.color
            body.fillColor = color.cgColor
            body.shadowColor = color.cgColor
            drawFace(newMood)
        }

        if case let .needsYou(count) = newMood, count > 1 {
            badge.string = "\(count)"
            badge.isHidden = false
        } else {
            badge.isHidden = true
        }
        CATransaction.commit()

        if changedKind { restartAnimations(newMood) }
    }

    private func sameKind(_ a: PetMood, _ b: PetMood?) -> Bool {
        switch (a, b) {
        case (.needsYou, .needsYou?), (.sleeping, .sleeping?), (.working, .working?),
             (.failed, .failed?), (.happy, .happy?), (.offline, .offline?):
            return true
        default:
            return false
        }
    }

    private func drawFace(_ mood: PetMood) {
        let ink = NSColor(white: 0.1, alpha: 0.88).cgColor
        let eyeRect = CGRect(x: 0, y: 0, width: 8, height: 12)

        func dot(width: CGFloat, height: CGFloat) -> CGPath {
            CGPath(ellipseIn: CGRect(x: (eyeRect.width - width) / 2, y: (eyeRect.height - height) / 2, width: width, height: height), transform: nil)
        }
        func arc(up: Bool) -> CGPath {
            let p = CGMutablePath()
            let y: CGFloat = up ? 4 : 8
            p.move(to: CGPoint(x: 0.5, y: y))
            p.addQuadCurve(to: CGPoint(x: 7.5, y: y), control: CGPoint(x: 4, y: up ? 10 : 2.5))
            return p
        }
        func cross() -> CGPath {
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 1, y: 3)); p.addLine(to: CGPoint(x: 7, y: 9))
            p.move(to: CGPoint(x: 7, y: 3)); p.addLine(to: CGPoint(x: 1, y: 9))
            return p
        }
        func line() -> CGPath {
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 1, y: 6)); p.addLine(to: CGPoint(x: 7, y: 6))
            return p
        }

        let filled: Bool
        let eyePath: CGPath
        let mouthPath = CGMutablePath()
        var accessoryText = ""
        var accessoryColor = NSColor.white

        switch mood {
        case .sleeping:
            eyePath = arc(up: false); filled = false
            mouthPath.addEllipse(in: CGRect(x: 4, y: 1.5, width: 2.5, height: 2.5))
            accessoryText = "z"; accessoryColor = NSColor(white: 0.85, alpha: 1)
        case .working:
            eyePath = dot(width: 5, height: 7); filled = true
            mouthPath.move(to: CGPoint(x: 3, y: 3)); mouthPath.addLine(to: CGPoint(x: 7, y: 3))
        case .needsYou:
            eyePath = dot(width: 6.5, height: 9.5); filled = true
            mouthPath.addEllipse(in: CGRect(x: 3, y: 0, width: 4, height: 5))
            accessoryText = "!"; accessoryColor = Palette.nsColor(.needsYou)
        case .failed:
            eyePath = cross(); filled = false
            mouthPath.move(to: CGPoint(x: 1.5, y: 1)); mouthPath.addQuadCurve(to: CGPoint(x: 8.5, y: 1), control: CGPoint(x: 5, y: 5.5))
        case .happy:
            eyePath = arc(up: true); filled = false
            mouthPath.move(to: CGPoint(x: 1, y: 5)); mouthPath.addQuadCurve(to: CGPoint(x: 9, y: 5), control: CGPoint(x: 5, y: -1))
            accessoryText = "✦"; accessoryColor = Palette.nsColor(.finished)
        case .offline:
            eyePath = line(); filled = false
            mouthPath.move(to: CGPoint(x: 3, y: 3)); mouthPath.addLine(to: CGPoint(x: 7, y: 3))
            accessoryText = "?"; accessoryColor = NSColor(white: 0.8, alpha: 1)
        }

        for eye in [leftEye, rightEye] {
            eye.path = eyePath
            eye.fillColor = filled ? ink : nil
            eye.strokeColor = filled ? nil : ink
            eye.lineWidth = 1.8
        }
        mouth.path = mouthPath
        mouth.fillColor = (mood == .sleeping || isNeedsYou(mood)) ? ink : nil
        accessory.string = accessoryText
        accessory.foregroundColor = accessoryColor.cgColor
    }

    private func isNeedsYou(_ mood: PetMood) -> Bool {
        if case .needsYou = mood { return true }
        return false
    }

    private func restartAnimations(_ mood: PetMood) {
        for l in [jump, squash, eyes, accessory, body, skinLayer] { l.removeAllAnimations() }
        accessory.opacity = 1

        if let skin {
            animateSkin(skin, mood)
            return
        }

        switch mood {
        case .sleeping, .offline:
            squash.add(loop("transform.scale.y", [1, 1.05, 1], duration: 3.2), forKey: "breathe")
            accessory.add(floatAway(), forKey: "float")
            body.shadowOpacity = 0.25
        case .working:
            jump.add(loop("transform.translation.y", [0, 1.8, 0], duration: 0.45), forKey: "bob")
            eyes.add(loop("transform.translation.x", [0, -2, -2, 2, 2, 0], duration: 3.2), forKey: "glance")
            eyes.add(blink(), forKey: "blink")
            body.add(loop("shadowOpacity", [0.4, 0.85, 0.4], duration: 1.4), forKey: "glow")
        case .needsYou:
            jump.add(loop("transform.translation.y", [0, 9, 0, 0], times: [0, 0.3, 0.6, 1], duration: 0.8), forKey: "hop")
            squash.add(loop("transform.scale.y", [0.86, 1.06, 1, 0.86], times: [0, 0.3, 0.6, 1], duration: 0.8), forKey: "squash")
            accessory.add(loop("transform.scale", [1, 1.3, 1], duration: 0.4), forKey: "pulse")
            body.shadowOpacity = 0.95
        case .failed:
            jump.add(loop("transform.translation.x", [0, -2.5, 2.5, -2.5, 2.5, 0, 0], times: [0, 0.05, 0.1, 0.15, 0.2, 0.25, 1], duration: 2.2), forKey: "shake")
            body.add(loop("shadowOpacity", [0.4, 0.9, 0.4], duration: 1.8), forKey: "glow")
        case .happy:
            jump.add(loop("transform.translation.y", [0, 4, 0, 0], times: [0, 0.2, 0.4, 1], duration: 1.6), forKey: "bounce")
            accessory.add(loop("transform.rotation.z", [0, Double.pi / 2, 0], duration: 2), forKey: "twinkle")
            accessory.add(loop("opacity", [1, 0.3, 1], duration: 1.2), forKey: "fade")
            body.shadowOpacity = 0.8
        }
    }

    private func animateSkin(_ skin: PetSkin, _ mood: PetMood) {
        guard let look = skin.moods[mood.key] else {
            skinLayer.contents = nil
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        skinLayer.contents = look.frames.first
        // A pack without its own offline picture looks greyed out instead.
        skinLayer.opacity = mood == .offline && look.isFallback ? 0.45 : 1
        CATransaction.commit()

        if look.frames.count > 1 {
            let frames = CAKeyframeAnimation(keyPath: "contents")
            frames.values = look.frames
            frames.keyTimes = (0...look.frames.count).map { NSNumber(value: Double($0) / Double(look.frames.count)) }
            frames.calculationMode = .discrete
            frames.duration = Double(look.frames.count) / look.fps
            frames.repeatCount = .infinity
            skinLayer.add(frames, forKey: "frames")
        }

        let h = Double(bodyRect.height)
        switch look.motion {
        case .none:
            break
        case .breathe:
            squash.add(loop("transform.scale.y", [1, 1.035, 1], duration: 3.2), forKey: "breathe")
        case .bob:
            jump.add(loop("transform.translation.y", [0, h * 0.03, 0], duration: 0.45), forKey: "bob")
        case .hop:
            jump.add(loop("transform.translation.y", [0, h * 0.16, 0, 0], times: [0, 0.3, 0.6, 1], duration: 0.8), forKey: "hop")
            squash.add(loop("transform.scale.y", [0.93, 1.03, 1, 0.93], times: [0, 0.3, 0.6, 1], duration: 0.8), forKey: "squash")
        case .shake:
            let d = h * 0.05
            jump.add(loop("transform.translation.x", [0, -d, d, -d, d, 0, 0], times: [0, 0.05, 0.1, 0.15, 0.2, 0.25, 1], duration: 2.2), forKey: "shake")
        case .bounce:
            jump.add(loop("transform.translation.y", [0, h * 0.08, 0, 0], times: [0, 0.2, 0.4, 1], duration: 1.6), forKey: "bounce")
        }
    }

    private func loop(_ keyPath: String, _ values: [Double], times: [Double]? = nil, duration: CFTimeInterval) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = times?.map { NSNumber(value: $0) }
        animation.duration = duration
        animation.repeatCount = .infinity
        animation.calculationMode = .cubic
        return animation
    }

    private func blink() -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "transform.scale.y")
        animation.values = [1, 1, 0.1, 1]
        animation.keyTimes = [0, 0.93, 0.96, 1]
        animation.duration = 4.2
        animation.repeatCount = .infinity
        return animation
    }

    /// A "z" that drifts up and fades, over and over.
    private func floatAway() -> CAAnimationGroup {
        let rise = CABasicAnimation(keyPath: "transform.translation.y")
        rise.fromValue = 0
        rise.toValue = 12
        let drift = CABasicAnimation(keyPath: "transform.translation.x")
        drift.fromValue = 0
        drift.toValue = 5
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 0]
        fade.keyTimes = [0, 0.3, 1]
        let group = CAAnimationGroup()
        group.animations = [rise, drift, fade]
        group.duration = 2.6
        group.repeatCount = .infinity
        return group
    }

    // MARK: Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bodyFrame,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }

    /// Only the pet itself is clickable; the transparent margin passes clicks through.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bodyFrame.contains(local) ? self : nil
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
        if !didDrag { onClick?() }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = menuProvider?() else { return }
        onContextMenu?(true)
        NSMenu.popUpContextMenu(menu, with: event, for: self)   // returns when the menu closes
        onContextMenu?(false)
    }
}
