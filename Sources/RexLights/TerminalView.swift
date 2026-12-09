import AppKit
import RexLightsCore
import SwiftUI

/// Draws a terminal's screen as text, anchored to its bottom-left corner:
/// the newest output and the agent's prompt are at the bottom, so when the
/// screen is taller or wider than the view, the top and the right are cut.
struct TerminalView: View {
    let screen: TerminalScreen?
    let fontSize: CGFloat
    /// Rewrap the bottom of the screen to the view's width instead of
    /// cutting the right side off: for views much narrower than the terminal.
    var reflow = false

    static let background = Color(nsColor: TerminalPalette.background)

    var body: some View {
        // The background takes exactly the space offered; the text hangs off
        // its bottom-left corner at its natural size and is cut to it.
        Self.background
            .overlay(alignment: .bottomLeading) {
                if let screen {
                    if reflow {
                        GeometryReader { geo in
                            TerminalGrid(screen: fitted(screen, in: geo.size), fontSize: fontSize)
                                .padding(.horizontal, horizontalPadding)
                                .padding(.vertical, verticalPadding)
                                .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
                        }
                        // Older lines fade out at the top rather than being cut in half.
                        .overlay(alignment: .top) {
                            LinearGradient(colors: [Self.background, Self.background.opacity(0)], startPoint: .top, endPoint: .bottom)
                                .frame(height: fontSize * 2)
                                .allowsHitTesting(false)
                        }
                    } else {
                        TerminalGrid(screen: screen, fontSize: fontSize)
                            .padding(.horizontal, horizontalPadding)
                            .padding(.vertical, verticalPadding)
                    }
                }
            }
            .overlay {
                if screen == nil {
                    Text(L("Reading the screen…", "正在读取画面…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Terminal screen", "终端画面"))
        .accessibilityValue(screen.map { $0.texts.suffix(6).joined(separator: "\n") } ?? "")
    }

    private var horizontalPadding: CGFloat { max(4, fontSize * 0.9) }
    private var verticalPadding: CGFloat { max(3, fontSize * 0.6) }

    /// As many columns and lines as fit in `size` at this font size.
    private func fitted(_ screen: TerminalScreen, in size: CGSize) -> TerminalScreen {
        let metrics = TerminalPalette.metrics(fontSize)
        let columns = Int((size.width - horizontalPadding * 2) / metrics.cell)
        let rows = Int((size.height - verticalPadding * 2) / metrics.line)
        return TerminalScreen(lines: screen.reflowed(columns: columns, maxLines: rows), columns: columns, rows: rows)
    }
}

/// Terminal colors: Rex exports most colors as RGB; palette entries and the
/// defaults come from here.
enum TerminalPalette {
    static let background = NSColor(srgbRed: 0.055, green: 0.067, blue: 0.086, alpha: 1)
    static let foreground = NSColor(srgbRed: 0.83, green: 0.85, blue: 0.87, alpha: 1)

    private static let ansi: [UInt32] = [
        0x1d1f21, 0xcc6666, 0xb5bd68, 0xf0c674, 0x81a2be, 0xb294bb, 0x8abeb7, 0xc5c8c6,
        0x666666, 0xd54e53, 0xb9ca4a, 0xe7c547, 0x7aa6da, 0xc397d8, 0x70c0b1, 0xeaeaea,
    ]

    static func color(_ c: TermColor) -> NSColor {
        switch c {
        case let .rgb(r, g, b):
            return NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        case let .palette(i):
            return hex(paletteValue(i))
        }
    }

    /// The xterm 256-color palette, with a dark theme's first 16.
    static func paletteValue(_ i: Int) -> UInt32 {
        switch i {
        case 0..<16:
            return ansi[i]
        case 16..<232:
            let n = i - 16
            let steps: [UInt32] = [0, 95, 135, 175, 215, 255]
            return steps[n / 36] << 16 | steps[(n / 6) % 6] << 8 | steps[n % 6]
        case 232..<256:
            let v = UInt32(8 + (i - 232) * 10)
            return v << 16 | v << 8 | v
        default:
            return 0xd4d8de
        }
    }

    private static func hex(_ v: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    /// The width of one column and the height of one line of monospaced text.
    static func metrics(_ fontSize: CGFloat) -> (cell: CGFloat, line: CGFloat) {
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let cell = ("0" as NSString).size(withAttributes: [.font: font]).width
        return (max(cell, 1), max(NSLayoutManager().defaultLineHeight(for: font), 1))
    }
}

/// Draws a screen on the terminal's grid: every character starts at its own
/// column, two columns for CJK and emoji. Text layout can't keep that. The
/// monospaced font has no CJK, so those characters come from a fallback
/// font about one em wide (punctuation half that, and squeezed or not
/// depending on its neighbours) where the terminal gives them 1.2 em, and
/// each line drifted left by a bit per character: a TUI's borders and
/// right-aligned columns no longer lined up.
struct TerminalGrid: NSViewRepresentable {
    let screen: TerminalScreen
    let fontSize: CGFloat

    func makeNSView(context: Context) -> TerminalGridView { TerminalGridView() }

    func updateNSView(_ view: TerminalGridView, context: Context) {
        view.show(screen.lines, fontSize: fontSize)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TerminalGridView, context: Context) -> CGSize? {
        nsView.contentSize
    }
}

final class TerminalGridView: NSView {
    private var lines: [TermLine] = []
    private var fontSize: CGFloat = 0
    private var metrics: (cell: CGFloat, line: CGFloat) = (1, 1)
    private(set) var contentSize = CGSize.zero

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { contentSize }
    // Clicks belong to the SwiftUI view around it (tap to jump).
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ lines: [TermLine], fontSize: CGFloat) {
        guard lines != self.lines || fontSize != self.fontSize else { return }
        self.lines = lines
        self.fontSize = fontSize
        metrics = TerminalPalette.metrics(fontSize)
        let columns = lines.map { line in line.runs.reduce(0) { $0 + Self.columns($1.text) } }.max() ?? 0
        // An empty screen still takes a line's height.
        contentSize = CGSize(width: CGFloat(max(columns, 1)) * metrics.cell, height: CGFloat(max(lines.count, 1)) * metrics.line)
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    private static func columns(_ text: String) -> Int {
        text.reduce(0) { $0 + TermLine.width($1) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let cell = metrics.cell
        let regular = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        // The baseline sits where a line of the monospaced font puts it,
        // whatever font a character falls back to.
        let baseline = (metrics.line - (regular.ascender - regular.descender)) / 2 + regular.ascender
        for (row, line) in lines.enumerated() {
            let top = CGFloat(row) * metrics.line
            guard top < dirtyRect.maxY, top + metrics.line > dirtyRect.minY else { continue }
            var column = 0
            for run in line.runs {
                let style = run.style
                let font = Self.font(fontSize, bold: style.bold, italic: style.italic)
                var color = style.foreground.map(TerminalPalette.color) ?? TerminalPalette.foreground
                if style.faint { color = color.withAlphaComponent(0.55) }
                var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
                if style.underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
                if let background = style.background {
                    TerminalPalette.color(background).setFill()
                    NSRect(x: CGFloat(column) * cell, y: top, width: CGFloat(Self.columns(run.text)) * cell, height: metrics.line).fill()
                }

                // Characters that are exactly their cells wide go out in one
                // piece; any other is drawn alone, centered on its cells.
                var piece = ""
                var pieceColumn = column
                func flush() {
                    guard !piece.isEmpty else { return }
                    Self.draw(piece, attributes, x: CGFloat(pieceColumn) * cell, baseline: top + baseline)
                    piece = ""
                }
                for character in run.text {
                    let width = TermLine.width(character)
                    let wanted = CGFloat(width) * cell
                    let advance = CellFit.advance(character, font: font, cell: cell)
                    if abs(advance - wanted) < 0.05 {
                        if piece.isEmpty { pieceColumn = column }
                        piece.append(character)
                    } else {
                        flush()
                        Self.draw(String(character), attributes, x: CGFloat(column) * cell + (wanted - advance) / 2, baseline: top + baseline)
                    }
                    column += width
                }
                flush()
            }
        }
    }

    private static func draw(_ text: String, _ attributes: [NSAttributedString.Key: Any], x: CGFloat, baseline: CGFloat) {
        // Without .usesLineFragmentOrigin the point is the baseline's start,
        // so a fallback font's taller line doesn't push the glyph down.
        NSAttributedString(string: text, attributes: attributes)
            .draw(with: NSRect(x: x, y: baseline, width: 10_000, height: 0), options: [])
    }

    private static func font(_ size: CGFloat, bold: Bool, italic: Bool) -> NSFont {
        let font = NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .semibold : .regular)
        guard italic else { return font }
        return NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
    }
}

/// How wide each character really comes out, measured once per font.
enum CellFit {
    private struct Key: Hashable {
        var character: Character
        var font: String
        var size: CGFloat
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var advances: [Key: CGFloat] = [:]

    static func advance(_ character: Character, font: NSFont, cell: CGFloat) -> CGFloat {
        // Plain ASCII is in the monospaced font: one cell.
        if let ascii = character.asciiValue, ascii >= 0x20, ascii < 0x7F { return cell }
        let key = Key(character: character, font: font.fontName, size: font.pointSize)
        lock.lock()
        defer { lock.unlock() }
        if let advance = advances[key] { return advance }
        let advance = NSAttributedString(string: String(character), attributes: [.font: font]).size().width
        advances[key] = advance
        return advance
    }
}
