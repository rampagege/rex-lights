import CoreGraphics
import Foundation

/// How long each light is.
public enum LEDSizing {
    /// Lights are `maxLength` long until there are more than `fullCount` of
    /// them; after that they shrink to keep the bar about the same length,
    /// but never below `minLength`.
    public static func length(count: Int, minLength: Double, maxLength: Double, fullCount: Int = 8) -> Double {
        let upper = max(maxLength, 1)
        let lower = min(max(minLength, 1), upper)
        guard count > fullCount else { return upper }
        let budget = upper * Double(fullCount)
        return min(upper, max(lower, budget / Double(count)))
    }
}

/// What the menu bar icon shows. It stays as quiet as the icons around it:
/// its lights are lit while any agent works or waits and dim when all are
/// idle, and only the most urgent state that wants you (needs you, then
/// failed, then just finished) gets a colored badge and a count.
public enum MenuBarSummary {
    public struct Icon: Equatable, Sendable {
        public var lit: Bool
        public var badge: Signal?
        /// How many agents are in the badge's state; 0 without a badge.
        public var count: Int

        public init(lit: Bool, badge: Signal? = nil, count: Int = 0) {
            self.lit = lit
            self.badge = badge
            self.count = count
        }
    }

    public static func icon(counts: [Signal: Int]) -> Icon {
        for signal in [Signal.needsYou, .failed, .finished] {
            if let n = counts[signal], n > 0 { return Icon(lit: true, badge: signal, count: n) }
        }
        return Icon(lit: (counts[.working] ?? 0) > 0)
    }
}

/// Picks which agents the caption cycles through.
public enum CaptionPicker {
    /// Agents worth a caption, most urgent first. When any agent needs the
    /// user, only those are shown, so the request isn't drowned out. Within a
    /// signal, the most recently updated comes first.
    public static func candidates(_ items: [(agent: Agent, signal: Signal)]) -> [Agent] {
        let active = items.filter { $0.signal != .resting }
        let pool = active.contains { $0.signal == .needsYou }
            ? active.filter { $0.signal == .needsYou }
            : active
        return pool.sorted { a, b in
            if a.signal != b.signal { return a.signal < b.signal }
            return (a.agent.updatedAt ?? .distantPast) > (b.agent.updatedAt ?? .distantPast)
        }.map(\.agent)
    }
}

/// What the user can adjust about the bar. Lengths are in points at 100%.
public struct BarLayout: Equatable, Sendable {
    public var ledMinLength: CGFloat
    public var ledMaxLength: CGFloat
    public var separators: Bool
    public var caption: Bool
    public var captionWidth: CGFloat
    /// The lights' thickness.
    public var ledHeight: CGFloat = 6
    /// Multiplies every size, text included.
    public var scale: CGFloat = 1
    /// A round button at the right end that opens every agent's screen.
    public var overviewButton = false
    /// Room right after the lights for the button that shows or hides the
    /// caption (drawn only while the pointer is on the bar).
    public var captionToggle = false

    public init(
        ledMinLength: CGFloat, ledMaxLength: CGFloat, separators: Bool, caption: Bool, captionWidth: CGFloat,
        ledHeight: CGFloat = 6, scale: CGFloat = 1, overviewButton: Bool = false, captionToggle: Bool = false
    ) {
        self.ledMinLength = ledMinLength
        self.ledMaxLength = ledMaxLength
        self.separators = separators
        self.caption = caption
        self.captionWidth = captionWidth
        self.ledHeight = ledHeight
        self.scale = scale
        self.overviewButton = overviewButton
        self.captionToggle = captionToggle
    }

    public var metrics: BarMetrics { BarMetrics(self) }

    /// A light's length for `count` lights, scaled.
    public func ledLength(count: Int) -> CGFloat {
        CGFloat(LEDSizing.length(count: count, minLength: Double(ledMinLength), maxLength: Double(ledMaxLength))) * scale
    }

    /// The gap before a light, wider between sessions when separators are on.
    public func gap(sameSession: Bool) -> CGFloat {
        sameSession || !separators ? metrics.ledGap : metrics.sessionGap
    }
}

/// The bar's measurements for a layout, scale applied. Everything follows the
/// lights' thickness, so thick lights get a taller capsule, wider gaps and a
/// bigger glow; at the defaults (6 pt, 100%) this is the original bar.
public struct BarMetrics: Equatable, Sendable {
    public let ledHeight: CGFloat
    public let capsuleHeight: CGFloat
    /// Room around the capsule for the lights' glow.
    public let glowPad: CGFloat
    public let glowRadius: CGFloat
    public let hPad: CGFloat
    public let ledGap: CGFloat
    public let sessionGap: CGFloat
    public let captionGap: CGFloat
    public let fontSize: CGFloat
    public let hitSlop: CGFloat
    /// The overview button: a circle inside the capsule's right end cap,
    /// `buttonInset` from its edges, after a `buttonGap` with a divider.
    public let buttonSize: CGFloat
    public let buttonInset: CGFloat
    public let buttonGap: CGFloat
    /// The caption toggle: a circle `toggleSize` wide, `toggleGap` after the lights.
    public let toggleSize: CGFloat
    public let toggleGap: CGFloat

    public init(_ layout: BarLayout) {
        let s = layout.scale
        let led = layout.ledHeight
        let capsule = max(18, led + 12)
        let glow = max(5, led * 0.8)
        ledHeight = led * s
        capsuleHeight = capsule * s
        glowRadius = glow * s
        glowPad = max(8, glow + 3) * s
        hPad = ((capsule - led) / 2 + 3) * s
        ledGap = max(5, led * 0.8) * s
        sessionGap = (max(5, led * 0.8) + 8) * s
        captionGap = 10 * s
        fontSize = 11 * s
        hitSlop = 3 * s
        buttonInset = 2 * s
        buttonSize = (capsule - 4) * s
        buttonGap = 9 * s
        toggleSize = (capsule - 6) * s
        toggleGap = 6 * s
    }
}

/// Moving a selection around the overview's columns of cards with the arrow keys.
public enum OverviewNavigation {
    public enum Direction: Sendable { case up, down, left, right }

    /// Up and down stay in the column; left and right go to the card at the
    /// same height in the next column (or its last one). With nothing
    /// selected, or the selection gone, the first card.
    public static func move(_ direction: Direction, from selected: String?, in columns: [[String]]) -> String? {
        let columns = columns.filter { !$0.isEmpty }
        guard !columns.isEmpty else { return nil }
        guard let selected,
              let c = columns.firstIndex(where: { $0.contains(selected) }),
              let r = columns[c].firstIndex(of: selected)
        else { return columns[0][0] }
        switch direction {
        case .up: return columns[c][max(r - 1, 0)]
        case .down: return columns[c][min(r + 1, columns[c].count - 1)]
        case .left, .right:
            let to = direction == .left ? c - 1 : c + 1
            guard columns.indices.contains(to) else { return selected }
            return columns[to][min(r, columns[to].count - 1)]
        }
    }
}

/// The overview's wall of screens, like a multi-camera monitor: every agent
/// one tile of the same size, in a grid. Picks the number of columns that
/// makes the tiles biggest while all of them fit on one screen (each count
/// is limited by the width or by the height its rows need); only when even
/// the smallest tiles don't fit does the grid get taller and scroll.
public enum OverviewGrid {
    public struct Result: Equatable, Sendable {
        public var columns: Int
        public var tileWidth: CGFloat
        /// Everything fits in the height given, no scrolling.
        public var fits: Bool
    }

    public static let gap: CGFloat = 20
    /// A tile's screen is this many times its width high…
    public static let aspect: CGFloat = 0.56
    /// …plus its name and details below.
    public static let footer: CGFloat = 56
    public static let minWidth: CGFloat = 260
    public static let maxWidth: CGFloat = 720

    public static func tileHeight(width: CGFloat) -> CGFloat { (width * aspect).rounded() + footer }

    public static func layout(count: Int, width: CGFloat, height: CGFloat) -> Result {
        guard count > 0 else { return Result(columns: 1, tileWidth: maxWidth, fits: true) }
        var best: Result?
        var most: Result?
        for columns in 1...count {
            let byWidth = min(maxWidth, ((width - gap * CGFloat(columns - 1)) / CGFloat(columns)).rounded(.down))
            guard byWidth >= minWidth else { break }
            let rows = (count + columns - 1) / columns
            let rowHeight = (height - gap * CGFloat(rows - 1)) / CGFloat(rows)
            let byHeight = ((rowHeight - footer) / aspect).rounded(.down)
            let tile = min(byWidth, byHeight)
            if tile >= minWidth, tile > (best?.tileWidth ?? 0) {
                best = Result(columns: columns, tileWidth: tile, fits: true)
            }
            most = Result(columns: columns, tileWidth: byWidth, fits: false)
        }
        return best ?? most ?? Result(columns: 1, tileWidth: max(minWidth, min(maxWidth, width)), fits: false)
    }

    /// Tile indexes column by column, for the arrow keys.
    public static func columns(count: Int, columns: Int) -> [[Int]] {
        (0..<max(columns, 1)).map { c in Array(stride(from: c, to: count, by: max(columns, 1))) }
    }
}

/// The overview's state filter: everything (nil), or agents in one state.
public enum OverviewFilter {
    public static let order: [Signal] = [.needsYou, .failed, .working, .finished, .resting]

    /// What to offer: everything, then each state that has agents, plus the
    /// active one even when its last agent has moved on (so it doesn't vanish
    /// from under the pointer).
    public static func choices(counts: [Signal: Int], active: Signal?) -> [Signal?] {
        [nil] + order.filter { (counts[$0] ?? 0) > 0 || $0 == active }.map { Optional($0) }
    }

    /// The next choice for Tab (or the one before, for Shift-Tab), wrapping around.
    public static func step(from active: Signal?, in choices: [Signal?], backwards: Bool = false) -> Signal? {
        guard !choices.isEmpty else { return nil }
        let i = choices.firstIndex { $0 == active } ?? 0
        let n = choices.count
        return choices[(i + (backwards ? n - 1 : 1)) % n]
    }
}

/// Which horizontal point a resizing light bar stays anchored to. Remembering
/// this explicitly — instead of deriving the next position from the window's
/// integer-rounded frame — keeps a centered bar from drifting off center across
/// odd-width resizes, caption toggles, temporary edge clamps or screen changes.
public enum BarAnchor: Equatable, Sendable {
    /// Horizontally centered on whichever screen the bar sits on.
    case screenCenter
    /// Pinned by its left edge (`minX` in screen coordinates).
    case left(CGFloat)
    /// Pinned by an explicit horizontal center (`midX` in screen coordinates).
    case center(CGFloat)
    /// Pinned by its right edge (`maxX` in screen coordinates).
    case right(CGFloat)

    /// Dragging (or migrating a saved frame) within this distance of the
    /// screen's horizontal center snaps to `.screenCenter`.
    public static let centerSnap: CGFloat = 12

    public static func from(frame: CGRect, screen: CGRect) -> BarAnchor {
        if abs(frame.midX - screen.midX) <= centerSnap { return .screenCenter }
        let relative = (frame.midX - screen.minX) / max(screen.width, 1)
        if relative < 1.0 / 3 { return .left(frame.minX) }
        if relative > 2.0 / 3 { return .right(frame.maxX) }
        return .center(frame.midX)
    }

    public func originX(forWidth width: CGFloat, screen: CGRect) -> CGFloat {
        switch self {
        case .screenCenter: return (screen.midX - width / 2).rounded()
        case let .left(x): return x.rounded()
        case let .center(midX): return (midX - width / 2).rounded()
        case let .right(maxX): return (maxX - width).rounded()
        }
    }

    public var stored: String {
        switch self {
        case .screenCenter: return "screenCenter"
        case let .left(x): return "left:\(x)"
        case let .center(x): return "center:\(x)"
        case let .right(x): return "right:\(x)"
        }
    }

    public init?(stored: String) {
        if stored == "screenCenter" { self = .screenCenter; return }
        let parts = stored.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let value = Double(parts[1]) else { return nil }
        switch parts[0] {
        case "left": self = .left(CGFloat(value))
        case "center": self = .center(CGFloat(value))
        case "right": self = .right(CGFloat(value))
        default: return nil
        }
    }
}
