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
                            Text(TerminalPalette.attributed(fitted(screen, in: geo.size), fontSize: fontSize))
                                .lineSpacing(0)
                                .fixedSize()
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
                        Text(TerminalPalette.attributed(screen, fontSize: fontSize))
                            .lineSpacing(0)
                            .fixedSize()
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
        // CJK falls back to a taller font; leave room so the top line isn't cut.
        let rows = Int((size.height - verticalPadding * 2) / (metrics.line * 1.1))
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

    static func attributed(_ screen: TerminalScreen, fontSize: CGFloat) -> AttributedString {
        let regular = Font.system(size: fontSize, weight: .regular, design: .monospaced)
        let bold = Font.system(size: fontSize, weight: .semibold, design: .monospaced)
        var result = AttributedString()
        for (i, line) in screen.lines.enumerated() {
            for run in line.runs {
                var piece = AttributedString(run.text)
                var fg = run.style.foreground.map(color) ?? foreground
                if run.style.faint { fg = fg.withAlphaComponent(0.55) }
                piece.foregroundColor = Color(nsColor: fg)
                if let bg = run.style.background { piece.backgroundColor = Color(nsColor: color(bg)) }
                piece.font = run.style.bold ? bold : regular
                if run.style.italic { piece.font = (run.style.bold ? bold : regular).italic() }
                if run.style.underline { piece.underlineStyle = .single }
                result += piece
            }
            if i < screen.lines.count - 1 { result += AttributedString("\n") }
        }
        // An empty screen still needs a line's height.
        if result.characters.isEmpty {
            var space = AttributedString(" ")
            space.font = regular
            result = space
        }
        return result
    }
}
