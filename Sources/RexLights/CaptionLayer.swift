import AppKit
import QuartzCore
import RexLightsCore

/// One line of text clipped to a fixed width. Text that doesn't fit scrolls
/// back and forth like a marquee, driven by Core Animation.
final class CaptionLayer: CALayer {
    private let text = CATextLayer()
    private var current: NSAttributedString?
    private var textWidth: CGFloat = 0

    /// How long one full scroll takes, so the caller can wait for it before
    /// moving to the next caption.
    private(set) var cycleDuration: TimeInterval = 0

    static var font: NSFont { font(scale: 1) }

    static func font(scale: CGFloat) -> NSFont { .systemFont(ofSize: 11 * scale, weight: .medium) }

    /// The bar's size multiplier: text is re-set at this size and scrolls
    /// proportionally faster, so it reads the same at any size.
    var zoom: CGFloat = 1

    override init() {
        super.init()
        masksToBounds = true
        text.anchorPoint = CGPoint(x: 0, y: 0.5)
        text.truncationMode = .none
        text.isWrapped = false
        addSublayer(text)
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func setScale(_ scale: CGFloat) {
        contentsScale = scale
        text.contentsScale = scale
    }

    func show(_ original: NSAttributedString) {
        let string = NSMutableAttributedString(attributedString: original)
        string.addAttribute(.font, value: Self.font(scale: zoom), range: NSRange(location: 0, length: string.length))
        let changed = string != current
        current = string
        let size = string.size()
        textWidth = ceil(size.width)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        text.string = string
        text.bounds = CGRect(x: 0, y: 0, width: textWidth + 2, height: ceil(size.height))
        text.position = CGPoint(x: 0, y: bounds.midY)
        CATransaction.commit()

        if changed || text.animation(forKey: "marquee") == nil {
            restartMarquee()
        }
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        text.position = CGPoint(x: 0, y: bounds.midY)
        CATransaction.commit()
        restartMarquee()
    }

    private func restartMarquee() {
        text.removeAnimation(forKey: "marquee")
        let overflow = textWidth - bounds.width
        guard overflow > 1 else {
            cycleDuration = 0
            return
        }
        let hold: TimeInterval = 1.4
        let scroll = TimeInterval(overflow / (28 * zoom)) // points per second
        let total = hold * 2 + scroll * 2
        let animation = CAKeyframeAnimation(keyPath: "position.x")
        animation.values = [0, 0, -overflow, -overflow, 0]
        animation.keyTimes = [
            0,
            NSNumber(value: hold / total),
            NSNumber(value: (hold + scroll) / total),
            NSNumber(value: (hold * 2 + scroll) / total),
            1,
        ]
        animation.duration = total
        animation.repeatCount = .infinity
        animation.calculationMode = .linear
        text.add(animation, forKey: "marquee")
        cycleDuration = hold + scroll + hold
    }

    /// Builds a caption: colored status, then title, then latest message.
    static func string(for agent: Agent?, signal: Signal?, connection: AgentMonitor.Connection) -> NSAttributedString {
        let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(white: 1, alpha: 0.88)]
        guard let agent, let signal else {
            let message: String
            switch connection {
            case .missingCLI: message = L("rex command not found", "找不到 rex 命令")
            case .offline: message = L("Rex not connected", "Rex 未连接")
            case .starting: message = L("Connecting to Rex…", "正在连接 Rex…")
            case .connected: message = L("All quiet", "都歇着呢")
            }
            return NSAttributedString(string: message, attributes: base.merging(
                [.foregroundColor: NSColor(white: 1, alpha: 0.45)], uniquingKeysWith: { $1 }
            ))
        }
        let result = NSMutableAttributedString(
            string: Palette.label(for: agent, signal: signal),
            attributes: base.merging([.foregroundColor: Palette.nsColor(signal, state: agent.state)], uniquingKeysWith: { $1 })
        )
        result.append(NSAttributedString(string: "  \(agent.title)", attributes: base))
        if let msg = agent.msg {
            result.append(NSAttributedString(
                string: "  ·  \(msg)",
                attributes: base.merging([.foregroundColor: NSColor(white: 1, alpha: 0.55)], uniquingKeysWith: { $1 })
            ))
        }
        return result
    }
}
