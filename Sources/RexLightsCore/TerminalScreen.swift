import Foundation

/// A terminal color as Rex's HTML export writes it: an exact RGB value, or an
/// index into the terminal's palette (`var(--vt-palette-N)`).
public enum TermColor: Hashable, Sendable {
    case rgb(UInt8, UInt8, UInt8)
    case palette(Int)
}

public struct TermStyle: Hashable, Sendable {
    public var foreground: TermColor?
    public var background: TermColor?
    public var bold = false
    public var italic = false
    /// SGR 2, exported as `opacity: 0.5`.
    public var faint = false
    public var underline = false
    public var link = false

    public init(
        foreground: TermColor? = nil, background: TermColor? = nil,
        bold: Bool = false, italic: Bool = false, faint: Bool = false, underline: Bool = false, link: Bool = false
    ) {
        self.foreground = foreground
        self.background = background
        self.bold = bold
        self.italic = italic
        self.faint = faint
        self.underline = underline
        self.link = link
    }
}

/// A stretch of text in one style.
public struct TermRun: Equatable, Sendable {
    public var text: String
    public var style: TermStyle

    public init(_ text: String, _ style: TermStyle = TermStyle()) {
        self.text = text
        self.style = style
    }
}

public struct TermLine: Equatable, Sendable {
    public var runs: [TermRun]

    public init(_ runs: [TermRun] = []) { self.runs = runs }

    public var text: String { runs.map(\.text).joined() }
}

/// What a terminal shows right now: its last `rows` lines.
public struct TerminalScreen: Equatable, Sendable {
    public var lines: [TermLine]
    public var columns: Int
    public var rows: Int
    /// The terminal's foreground process, and the processes that own its
    /// status records (the agents). Typing is only safe while they match.
    public var foregroundPID: Int?
    public var agentPIDs: [Int]

    /// Lines kept when the terminal's size is unknown.
    public static let fallbackRows = 200

    public init(lines: [TermLine], columns: Int, rows: Int, foregroundPID: Int? = nil, agentPIDs: [Int] = []) {
        self.lines = lines
        self.columns = columns
        self.rows = rows
        self.foregroundPID = foregroundPID
        self.agentPIDs = agentPIDs
    }

    /// The screen from a `format` export of the screen and its scrollback:
    /// keeps only the last `rows` lines.
    public init(html: String, columns: Int, rows: Int, partial: Bool = false, foregroundPID: Int? = nil, agentPIDs: [Int] = []) {
        let all = TerminalHTML.parse(html, partial: partial)
        let keep = rows > 0 ? rows : Self.fallbackRows
        self.init(lines: Array(all.suffix(keep)), columns: columns, rows: rows, foregroundPID: foregroundPID, agentPIDs: agentPIDs)
    }

    public var texts: [String] { lines.map(\.text) }

    /// True when an agent that reports status is the program in front, so
    /// keys go to it. False when it has exited and left a shell (or another
    /// program) in front, or when that couldn't be read.
    public var agentInFront: Bool {
        guard let foregroundPID else { return false }
        return agentPIDs.contains(foregroundPID)
    }
}

/// Reads the HTML that a terminal block's `format` method returns with
/// `format: "html"`: one outer `<div style="white-space: pre">`, text with
/// newlines, and `<div style="display: inline; …">` around styled text.
/// Hyperlinks are `<a href>`, and their tags don't always nest properly, so
/// they only toggle the link flag. Non-ASCII text arrives as numeric entities.
public enum TerminalHTML {
    /// - Parameter partial: the text starts somewhere in the middle (the tail
    ///   of a long scrollback); everything up to the first newline is dropped.
    public static func parse(_ html: String, partial: Bool = false) -> [TermLine] {
        var bytes = Array(html.utf8)
        if partial, let newline = bytes.firstIndex(of: UInt8(ascii: "\n")) {
            bytes.removeSubrange(0...newline)
        }

        var lines: [TermLine] = []
        var runs: [TermRun] = []
        var pending: [UInt8] = []
        var stack: [TermStyle] = []
        var linkDepth = 0

        func style() -> TermStyle {
            var s = stack.last ?? TermStyle()
            s.link = linkDepth > 0
            return s
        }
        func flush() {
            guard !pending.isEmpty else { return }
            let text = String(decoding: pending, as: UTF8.self)
            pending.removeAll(keepingCapacity: true)
            let s = style()
            if let last = runs.last, last.style == s {
                runs[runs.count - 1].text += text
            } else {
                runs.append(TermRun(text, s))
            }
        }
        func endLine() {
            flush()
            lines.append(TermLine(runs))
            runs = []
        }

        var i = 0
        let n = bytes.count
        while i < n {
            let c = bytes[i]
            switch c {
            case UInt8(ascii: "<"):
                guard let close = bytes[i...].firstIndex(of: UInt8(ascii: ">")) else {
                    i = n
                    continue
                }
                let tag = String(decoding: bytes[(i + 1)..<close], as: UTF8.self)
                i = close + 1
                flush()
                let lower = tag.lowercased()
                if lower.hasPrefix("/div") {
                    if !stack.isEmpty { stack.removeLast() }
                } else if lower.hasPrefix("div") {
                    let css = attribute("style", in: tag) ?? ""
                    if css.contains("display: inline") || css.contains("display:inline") {
                        stack.append(merged(stack.last ?? TermStyle(), css: css))
                    } else {
                        // The outer block; its newlines are the screen's own.
                        stack.append(stack.last ?? TermStyle())
                    }
                } else if lower.hasPrefix("/a") {
                    linkDepth = max(0, linkDepth - 1)
                } else if lower.hasPrefix("a ") || lower == "a" {
                    linkDepth += 1
                } else if lower.hasPrefix("br") {
                    endLine()
                }
            case UInt8(ascii: "&"):
                let limit = min(n, i + 12)
                if let semi = bytes[i..<limit].firstIndex(of: UInt8(ascii: ";")),
                   let scalar = entity(String(decoding: bytes[(i + 1)..<semi], as: UTF8.self)) {
                    pending.append(contentsOf: Array(String(Character(scalar)).utf8))
                    i = semi + 1
                } else {
                    pending.append(c)
                    i += 1
                }
            case UInt8(ascii: "\n"):
                endLine()
                i += 1
            case UInt8(ascii: "\r"):
                i += 1
            default:
                pending.append(c)
                i += 1
            }
        }
        flush()
        if !runs.isEmpty { lines.append(TermLine(runs)) }
        return lines
    }

    // MARK: Pieces

    static func attribute(_ name: String, in tag: String) -> String? {
        guard let range = tag.range(of: name + "=\"") else { return nil }
        let rest = tag[range.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    static func merged(_ base: TermStyle, css: String) -> TermStyle {
        var s = base
        for declaration in css.split(separator: ";") {
            let parts = declaration.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            let value = parts[1].trimmingCharacters(in: .whitespaces).lowercased()
            switch key {
            case "color": s.foreground = color(value) ?? s.foreground
            case "background-color", "background": s.background = color(value) ?? s.background
            case "font-weight": s.bold = value == "bold" || (Int(value) ?? 400) >= 600
            case "font-style": s.italic = value == "italic"
            case "opacity": s.faint = (Double(value) ?? 1) < 1
            case "text-decoration", "text-decoration-line": s.underline = value.contains("underline")
            default: break
            }
        }
        return s
    }

    static func color(_ value: String) -> TermColor? {
        if value.hasPrefix("rgb") {
            let inside = value.drop { $0 != "(" }.dropFirst().prefix { $0 != ")" }
            let parts = inside.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count >= 3 else { return nil }
            return .rgb(UInt8(clamping: parts[0]), UInt8(clamping: parts[1]), UInt8(clamping: parts[2]))
        }
        if value.hasPrefix("var(--vt-palette-") {
            let digits = value.dropFirst("var(--vt-palette-".count).prefix { $0.isNumber }
            return Int(digits).map(TermColor.palette)
        }
        if value.hasPrefix("#") {
            let hex = value.dropFirst()
            guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return nil }
            return .rgb(UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF))
        }
        return nil
    }

    static func entity(_ body: String) -> Unicode.Scalar? {
        switch body {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "nbsp": return "\u{00A0}"
        default: break
        }
        if body.hasPrefix("#x") || body.hasPrefix("#X") {
            return UInt32(body.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init)
        }
        if body.hasPrefix("#") {
            return UInt32(body.dropFirst()).flatMap(Unicode.Scalar.init)
        }
        return nil
    }
}
