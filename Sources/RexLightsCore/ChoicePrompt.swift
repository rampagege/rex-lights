import Foundation

/// A numbered choice an agent is waiting on, read off the bottom of its
/// screen. Claude Code's permission and question prompts, Codex's approval
/// prompt and Antigravity's command prompt all look like this:
///
///     Do you want to proceed?
///     ❯ 1. Yes
///       2. Yes, and don't ask again for npm test commands
///       3. No, and tell Claude what to do differently (esc)
///
/// Only a list with a cursor (❯, › or >) on one of its items counts, so plain
/// numbered lists in an agent's answer are never mistaken for a prompt, and
/// a list with the agent's input box under it is history, not a prompt.
public struct ChoicePrompt: Equatable, Sendable {
    public struct Option: Equatable, Sendable {
        public var number: Int
        public var label: String

        public init(number: Int, label: String) {
            self.number = number
            self.label = label
        }
    }

    /// The line just above the options, such as "Do you want to proceed?".
    /// All of it for a question the agent asks in its own words, which can
    /// wrap and have several paragraphs (separated by a newline here).
    public var question: String?
    public var options: [Option]
    /// Index into `options` of the item the cursor is on.
    public var selected: Int
    /// What the prompt is about: the lines above the options, up to a rule
    /// or a dozen lines (for Claude Code, the command or the edit).
    public var context: [String]

    public init(question: String?, options: [Option], selected: Int, context: [String] = []) {
        self.question = question
        self.options = options
        self.selected = selected
        self.context = context
    }

    /// Identifies the prompt, regardless of where its cursor is: what is
    /// being asked about, the question and the options. Input is only sent
    /// while the screen still shows a prompt with this identity, so a new
    /// prompt with the same wording for a different command doesn't pass.
    public var identity: String {
        (context + ["?" + (question ?? "")] + options.map { "\($0.number). \($0.label)" }).joined(separator: "\n")
    }

    /// Arrow keys (Rex key names) that move the cursor from `selected` to
    /// `index`. Enter is pressed separately, after checking the move worked.
    public func moves(to index: Int) -> [String] {
        let delta = index - selected
        return Array(repeating: delta > 0 ? "down" : "up", count: abs(delta))
    }

    /// "1/2" when the prompt is one of several questions: Codex prints
    /// "1 of 2" above the question.
    public var step: String? {
        context.last.flatMap(Self.stepNumbers).map { "\($0.step)/\($0.total)" }
    }

    private static func stepNumbers(_ line: String) -> (step: Int, total: Int)? {
        let words = line.split(separator: " ")
        guard words.count == 3, words[1] == "of", let step = Int(words[0]), let total = Int(words[2]) else { return nil }
        return (step, total)
    }

    // MARK: Detection

    /// Claude Code's ("❯"), Codex's ("›") and Antigravity's (">") cursors.
    /// ">" also prefixes your own messages in Claude Code's transcript, so a
    /// ">" cursor on option 1 requires a prompt footer (navigation/cancel
    /// hint) below the list.
    static let cursors: Set<Character> = ["❯", "›", ">"]

    /// Lines that start with these belong to the transcript, not the prompt.
    static let transcriptMarks: Set<Character> = ["⏺", "•", "●", "○", "✻", "✶", "✳", "✢", "✽", "·", "⎿", "└"]

    static func isRule(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { "─━-═╌╍┄┅┈┉╭╮╰╯│ ".contains($0) }
    }

    /// Footer hints shown under a live choice prompt ("↑/↓ Navigate",
    /// "esc to cancel", "Press enter to confirm"). Used to tell a ">"
    /// prompt apart from a user's own numbered message in a transcript.
    static func hasPromptHint(_ below: [String]) -> Bool {
        below.contains { line in
            let lower = line.lowercased()
            return lower.contains("↑/↓")
                || lower.contains("navigate")
                || lower.contains("esc to ")
                || lower.contains("or esc")
                || lower.contains("enter to ")
                || lower.contains("press enter")
        }
    }

    struct OptionLine: Equatable {
        var indent: Int
        var cursorChar: Character?
        var cursor: Bool { cursorChar != nil }
        var number: Int
        var label: String
        /// Column where the label starts; wrapped lines line up with it.
        var labelColumn: Int
    }

    private static func isBlank(_ c: Character) -> Bool { c == " " || c == "\u{00A0}" }

    /// Parses "  ❯ 2. Label", "  > 1. Label" and "  2) Label".
    static func optionLine(_ line: String) -> OptionLine? {
        let chars = Array(line)
        var i = 0
        while i < chars.count, isBlank(chars[i]) { i += 1 }
        let indent = i
        var cursorChar: Character?
        if i < chars.count, cursors.contains(chars[i]) {
            cursorChar = chars[i]
            i += 1
            while i < chars.count, isBlank(chars[i]) { i += 1 }
        }
        let digitsStart = i
        while i < chars.count, chars[i].isASCII, chars[i].isNumber { i += 1 }
        guard (1...2).contains(i - digitsStart), let number = Int(String(chars[digitsStart..<i])) else { return nil }
        guard i < chars.count, chars[i] == "." || chars[i] == ")" else { return nil }
        i += 1
        guard i < chars.count, isBlank(chars[i]) else { return nil }
        while i < chars.count, isBlank(chars[i]) { i += 1 }
        let label = String(chars[i...]).trimmingCharacters(in: .whitespaces)
        guard !label.isEmpty else { return nil }
        return OptionLine(indent: indent, cursorChar: cursorChar, number: number, label: label, labelColumn: i)
    }

    /// A wrapped piece of an option's label: indented as far as the label.
    static func isContinuation(_ line: String, of option: OptionLine) -> Bool {
        guard optionLine(line) == nil, !isRule(line.trimmingCharacters(in: .whitespaces)) else { return false }
        let leading = line.prefix(while: isBlank).count
        return leading < line.count && leading >= option.labelColumn - 1
    }

    /// Finds the prompt in a screen's lines.
    /// - Parameters:
    ///   - window: how many lines from the bottom to look at.
    ///   - maxLinesBelow: non-empty lines allowed under the options (hints,
    ///     status lines). Anything further up is history, not a live prompt.
    public static func detect(in lines: [String], window: Int = 40, maxLinesBelow: Int = 8) -> ChoicePrompt? {
        // A program that draws at the top of a tall screen leaves blank rows
        // under its prompt; they don't count as "below".
        var content = lines[...]
        while let last = content.last, last.trimmingCharacters(in: .whitespaces).isEmpty { content = content.dropLast() }
        let slice = Array(content.suffix(window))

        // Runs of consecutively numbered options, with wrapped lines between.
        typealias Entry = (index: Int, option: OptionLine)
        var groups: [[Entry]] = []
        var current: [Entry] = []
        for (i, line) in slice.enumerated() {
            if let option = optionLine(line) {
                if let last = current.last, option.number == last.option.number + 1 {
                    current.append((i, option))
                } else {
                    if !current.isEmpty { groups.append(current) }
                    current = [(i, option)]
                }
            } else if let last = current.last, isContinuation(line, of: last.option) {
                continue
            } else if !current.isEmpty, isRule(line.trimmingCharacters(in: .whitespaces)) {
                // Claude Code puts a question's last option ("Chat about
                // this") under a rule: the list goes on if its numbering does.
                continue
            } else if !current.isEmpty {
                groups.append(current)
                current = []
            }
        }
        if !current.isEmpty { groups.append(current) }

        guard let group = groups.last, group.count >= 2, group[0].option.number == 1,
              group.filter({ $0.option.cursor }).count == 1
        else { return nil }

        // Labels, with their wrapped lines.
        var options: [Option] = []
        var end = 0
        for entry in group {
            var label = entry.option.label
            var i = entry.index + 1
            while i < slice.count, isContinuation(slice[i], of: entry.option) {
                label += " " + slice[i].trimmingCharacters(in: .whitespaces)
                i += 1
            }
            end = i
            options.append(Option(number: entry.option.number, label: label))
        }

        // Only a prompt at the bottom of the screen is live. While one is
        // up, agents hide their input box; a cursor or transcript line below
        // means the list is old output.
        let below = slice[end...].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard below.count <= maxLinesBelow else { return nil }
        guard !below.contains(where: { line in
            line.first.map { cursors.contains($0) || transcriptMarks.contains($0) } ?? false
        }) else { return nil }

        let selected = group.firstIndex { $0.option.cursor } ?? 0
        if group[selected].option.cursorChar == ">", selected == 0, !hasPromptHint(below) {
            return nil
        }

        // The question: the nearest non-empty line above, if it's close.
        var question: String?
        var questionIndex: Int?
        var j = group[0].index - 1
        while j >= max(0, group[0].index - 3) {
            let text = slice[j].trimmingCharacters(in: .whitespaces)
            if !text.isEmpty, !isRule(text) {
                // Claude Code draws a bar in front of a question.
                question = text.hasPrefix("│ ") ? String(text.dropFirst(2)).trimmingCharacters(in: .whitespaces) : text
                questionIndex = j
                break
            }
            j -= 1
        }
        if let last = questionIndex, let whole = wholeQuestion(in: slice, endingAt: last, below: below) {
            question = whole.text
            questionIndex = whole.start
        }

        // Context: what's above the question, up to a rule, the transcript
        // (its bullets and spinners change while you look), or 12 lines.
        var context: [String] = []
        var k = (questionIndex ?? group[0].index) - 1
        while k >= 0, context.count < 12 {
            let text = slice[k].trimmingCharacters(in: .whitespaces)
            if isRule(text) || text.first.map(transcriptMarks.contains) == true { break }
            if !text.isEmpty { context.insert(text, at: 0) }
            k -= 1
        }

        return ChoicePrompt(question: question, options: options, selected: selected, context: context)
    }

    /// The whole question ending at line `last`, where its start is certain:
    /// Claude Code draws a bar in front of every line; Codex (known by its
    /// footer) indents them under "• Queued follow-up inputs" or "1 of 2".
    /// Nil for other prompts: the lines above may be a command or an edit.
    private static func wholeQuestion(in lines: [String], endingAt last: Int, below: [String]) -> (text: String, start: Int)? {
        let barred = lines[last].trimmingCharacters(in: .whitespaces).hasPrefix("│ ")
        guard barred || below.contains(where: { $0.hasPrefix("enter submit") && $0.contains("] skip") }) else { return nil }

        var paragraphs: [[String]] = [[]]
        var start = last
        for i in stride(from: last, through: 0, by: -1) {
            var text = lines[i].trimmingCharacters(in: .whitespaces)
            if barred {
                guard text.hasPrefix("│") else { break }
                text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
            } else if !text.isEmpty {
                guard let first = lines[i].first, isBlank(first), !isRule(text), stepNumbers(text) == nil else { break }
            }
            if text.isEmpty {
                if !paragraphs[0].isEmpty { paragraphs.insert([], at: 0) }
            } else {
                paragraphs[0].insert(text, at: 0)
                start = i
            }
        }
        return (paragraphs.filter { !$0.isEmpty }.map(unwrap).joined(separator: "\n"), start)
    }

    /// Joins wrapped lines: with a space, except between two characters of a
    /// script written without spaces, such as Chinese.
    private static func unwrap(_ lines: [String]) -> String {
        lines.reduce(into: "") { text, line in
            if let left = text.unicodeScalars.last, let right = line.unicodeScalars.first,
               !(isWide(left) && isWide(right)) { text += " " }
            text += line
        }
    }

    /// Chinese and Japanese characters and full-width punctuation.
    private static func isWide(_ c: Unicode.Scalar) -> Bool {
        (0x2E80...0x9FFF).contains(c.value) || (0xF900...0xFAFF).contains(c.value)
            || (0xFF00...0xFFEF).contains(c.value) || (0x20000...0x3FFFF).contains(c.value)
    }
}

/// Questions Codex asked without stopping its work. It lists them above its
/// input box and shows them as a `ChoicePrompt`, one by one, after ⇧←:
///
///     • Queued follow-up inputs
///       ? 2 questions
///         ⇧← to answer
///     ─────────────────────────
///     › Ask Codex to do anything
public enum QueuedQuestions {
    /// The key that opens them (`rex send-key` name).
    public static let openKey = "shift+left"

    /// How many are waiting to be opened, or nil when the list isn't right
    /// above the input box or names another key.
    public static func count(in lines: [String]) -> Int? {
        let texts = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let hint = texts.lastIndex(of: "⇧← to answer"), hint > 0 else { return nil }
        // Next comes the input box: maybe a status line, a rule, then "›".
        guard texts[(hint + 1)...].prefix(4).contains(where: { $0.hasPrefix("›") }) else { return nil }
        let words = texts[hint - 1].split(separator: " ")
        guard words.count == 3, words[0] == "?", ["question", "questions"].contains(words[2]),
              let count = Int(words[1]), count > 0 else { return nil }
        return count
    }
}
