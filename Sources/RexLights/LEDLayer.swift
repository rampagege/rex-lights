import AppKit
import QuartzCore
import RexLightsCore

/// One light. Animations run in Core Animation's render server, so a bar full
/// of blinking lights costs the app almost no CPU.
final class LEDLayer: CALayer {
    private let body = CALayer()
    private let fill = CALayer()
    private let shimmer = CAGradientLayer()

    private struct Look: Equatable {
        var signal: Signal
        var state: AgentState
        var progress: Int?
    }

    private var look: Look?

    override init() {
        super.init()
        setUp()
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func setUp() {
        masksToBounds = false
        shadowOffset = .zero
        shadowRadius = 5
        shadowOpacity = 0

        body.masksToBounds = true
        addSublayer(body)
        body.addSublayer(fill)

        shimmer.startPoint = CGPoint(x: 0, y: 0.5)
        shimmer.endPoint = CGPoint(x: 1, y: 0.5)
        shimmer.colors = [
            NSColor(white: 1, alpha: 0).cgColor,
            NSColor(white: 1, alpha: 0.85).cgColor,
            NSColor(white: 1, alpha: 0).cgColor,
        ]
        shimmer.isHidden = true
        body.addSublayer(shimmer)
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let radius = bounds.height / 2
        body.frame = bounds
        body.cornerRadius = radius
        shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        layoutFill()
        shimmer.frame = CGRect(x: 0, y: 0, width: max(bounds.width * 0.7, 8), height: bounds.height)
        CATransaction.commit()
        if look?.signal == .working { addShimmerAnimation() }
    }

    private func layoutFill() {
        guard let look else { return }
        var frame = bounds
        if look.signal == .working, let progress = look.progress {
            frame.size.width = bounds.width * CGFloat(progress) / 100
        }
        fill.frame = frame
    }

    func apply(signal: Signal, state: AgentState, progress: Int?) {
        let newLook = Look(signal: signal, state: state, progress: progress)
        guard newLook != look else { return }
        let signalChanged = newLook.signal != look?.signal
        look = newLook

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let color = Palette.nsColor(signal, state: state)
        shadowColor = color.cgColor
        fill.backgroundColor = color.cgColor
        // With a percentage, the unfilled part of the light is a dim track.
        let showsTrack = signal == .working && progress != nil
        body.backgroundColor = showsTrack ? color.withAlphaComponent(0.28).cgColor : NSColor.clear.cgColor
        layoutFill()
        CATransaction.commit()

        if signalChanged { restartAnimations(for: signal) }
    }

    private func restartAnimations(for signal: Signal) {
        removeAllAnimations()
        shimmer.removeAllAnimations()
        shimmer.isHidden = true
        opacity = 1

        switch signal {
        case .needsYou:
            shadowOpacity = 0.9
            add(pulse("opacity", from: 1, to: 0.18, duration: 0.55), forKey: "blink")
        case .failed:
            shadowOpacity = 0.6
            add(pulse("shadowOpacity", from: 0.35, to: 0.95, duration: 1.6), forKey: "breathe")
        case .working:
            shadowOpacity = 0.55
            add(pulse("shadowOpacity", from: 0.3, to: 0.85, duration: 1.2), forKey: "breathe")
            shimmer.isHidden = false
            addShimmerAnimation()
        case .finished:
            shadowOpacity = 0.75
        case .resting:
            shadowOpacity = 0
        }
    }

    private func addShimmerAnimation() {
        let width = shimmer.bounds.width
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = -width / 2
        sweep.toValue = bounds.width + width / 2
        sweep.duration = 1.5
        sweep.repeatCount = .infinity
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        shimmer.add(sweep, forKey: "sweep")
    }

    private func pulse(_ keyPath: String, from: Float, to: Float, duration: CFTimeInterval) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        return animation
    }
}
