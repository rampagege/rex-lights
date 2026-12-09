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
    /// The process that reported each status record, by record id.
    public var owners: [String: Int]

    /// Lines kept when the terminal's size is unknown.
    public static let fallbackRows = 200

    public init(lines: [TermLine], columns: Int, rows: Int, foregroundPID: Int? = nil, owners: [String: Int] = [:]) {
        self.lines = lines
        self.columns = columns
        self.rows = rows
        self.foregroundPID = foregroundPID
        self.owners = owners
    }

    /// The screen from a `format` export of the screen and its scrollback:
    /// keeps only the last `rows` lines.
    public init(html: String, columns: Int, rows: Int, partial: Bool = false, foregroundPID: Int? = nil, owners: [String: Int] = [:]) {
        let all = TerminalHTML.parse(html, partial: partial)
        let keep = rows > 0 ? rows : Self.fallbackRows
        self.init(lines: Array(all.suffix(keep)), columns: columns, rows: rows, foregroundPID: foregroundPID, owners: owners)
    }

    public var texts: [String] { lines.map(\.text) }

    /// True when the process that reported `recordID` is the program in
    /// front, so keys go to it. False when it has exited and left a shell
    /// (or another program, maybe another agent) in front, or when that
    /// couldn't be read.
    public func inFront(record recordID: String) -> Bool {
        guard let foregroundPID else { return false }
        return owners[recordID] == foregroundPID
    }

    /// True when `recordID`'s process is in front and is `owner`, the one
    /// the person saw: agents run one after another in a pane can report
    /// under the same record.
    public func inFront(record recordID: String, owner: Int?) -> Bool {
        inFront(record: recordID) && owners[recordID] == owner
    }

    /// The record whose process is in front: the root (id "") when it is
    /// one of them, else the only one. Nil when none is, or several are
    /// and none is the root.
    public var recordInFront: String? {
        let front = owners.keys.filter(inFront(record:))
        if front.contains("") { return "" }
        return front.count == 1 ? front.first : nil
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

// MARK: - Reflowing

extension TerminalScreen {
    /// The bottom of the screen rewrapped to `columns`, for a view too narrow
    /// for the terminal: trailing spaces and blank lines at the bottom go,
    /// long lines wrap (after a space where one is late enough), rules are
    /// cut to the width, and only the last `maxLines` lines are kept.
    public func reflowed(columns: Int, maxLines: Int) -> [TermLine] {
        let columns = max(columns, 1)
        var source = lines.map { $0.trimmingTrailingSpaces() }
        while let last = source.last, last.text.isEmpty { source.removeLast() }
        // Every line becomes at least one, so older ones can't show anyway.
        source = Array(source.suffix(max(maxLines, 0)))
        let wrapped = source.flatMap { $0.wrapped(columns: columns) }
        return Array(wrapped.suffix(max(maxLines, 0)))
    }
}

extension TermLine {
    /// Columns a character takes in a terminal: two for CJK and emoji.
    public static func width(_ character: Character) -> Int {
        guard let value = character.unicodeScalars.first?.value else { return 1 }
        switch value {
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
             0xA000...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60,
             0xFFE0...0xFFE6, 0x1F300...0x1F64F, 0x1F900...0x1F9FF, 0x20000...0x3FFFD:
            return 2
        default:
            return 1
        }
    }

    func trimmingTrailingSpaces() -> TermLine {
        var runs = self.runs
        while let last = runs.last {
            var text = last.text
            while let c = text.last, c == " " || c == "\u{00A0}" { text.removeLast() }
            if text.isEmpty {
                runs.removeLast()
            } else {
                runs[runs.count - 1].text = text
                break
            }
        }
        return TermLine(runs)
    }

    /// A line drawn only with box-drawing characters (a separator).
    var isRule: Bool {
        let scalars = text.unicodeScalars.filter { $0 != " " }
        return scalars.count >= 3 && scalars.allSatisfy { (0x2500...0x257F).contains($0.value) }
    }

    func wrapped(columns: Int) -> [TermLine] {
        let cells = runs.flatMap { run in run.text.map { (character: $0, style: run.style) } }
        var result: [TermLine] = []
        var rest = cells[...]
        while true {
            var used = 0
            var fits = 0
            for cell in rest {
                let w = Self.width(cell.character)
                if used + w > columns { break }
                used += w
                fits += 1
            }
            if fits >= rest.count || isRule {
                // A rule is cut to the width; anything else that fits ends here.
                result.append(Self.build(rest.prefix(isRule ? fits : rest.count)))
                break
            }
            var cut = max(fits, 1)
            if let space = rest.prefix(fits).lastIndex(where: { $0.character == " " }) {
                let afterSpace = space - rest.startIndex + 1
                if afterSpace >= fits / 2 { cut = afterSpace }
            }
            result.append(Self.build(rest.prefix(cut)))
            rest = rest.dropFirst(cut)
        }
        return result
    }

    static func build<S: Sequence>(_ cells: S) -> TermLine where S.Element == (character: Character, style: TermStyle) {
        var runs: [TermRun] = []
        for cell in cells {
            if let last = runs.last, last.style == cell.style {
                runs[runs.count - 1].text.append(cell.character)
            } else {
                runs.append(TermRun(String(cell.character), cell.style))
            }
        }
        return TermLine(runs)
    }
}
