import Foundation
import Testing
@testable import RexLightsCore

// Shaped like `rex capture --format=html` (rex 0.1.0-preview.25): an outer
// pre div (every newline in it ends a screen line, the first one too), inline
// divs for styles, numeric entities for non-ASCII text, and a link whose tags
// cross a div's.
private let sampleHTML = """
<div style="font-family: monospace; white-space: pre;">
<div style="display: inline;color: rgb(255, 255, 255);">&#9210; </div><div style="display: inline;color: rgb(177, 185, 249);">Read</div>(src/app.ts)
  <div style="display: inline;color: rgb(153, 153, 153);">&#9151;  Read </div><div style="display: inline;color: rgb(153, 153, 153);font-weight: bold;">182</div><div style="display: inline;color: rgb(153, 153, 153);"> lines</div>
&#20013;&#25991; &amp; &lt;tag&gt; &quot;q&quot;
<div style="display: inline;color: var(--vt-palette-12);"><a href="https://example.com">link</div></a> after
<div style="display: inline;opacity: 0.5;">dim</div> <div style="display: inline;color: rgb(1, 2, 3);background-color: rgb(4, 5, 6);font-style: italic;">bg</div>
</div>
"""

@Suite("Terminal HTML")
struct TerminalHTMLTests {
    @Test func readsLinesAndText() {
        let lines = TerminalHTML.parse(sampleHTML)
        let texts = lines.map(\.text)
        #expect(texts == [
            "",
            "⏺ Read(src/app.ts)",
            "  ⎿  Read 182 lines",
            "中文 & <tag> \"q\"",
            "link after",
            "dim bg",
        ])
    }

    @Test func readsStyles() {
        let lines = TerminalHTML.parse(sampleHTML)
        let read = lines[1].runs
        #expect(read[0].style.foreground == .rgb(255, 255, 255))
        #expect(read[1] == TermRun("Read", TermStyle(foreground: .rgb(177, 185, 249))))
        #expect(read[2].style == TermStyle())

        let bold = lines[2].runs.first { $0.text == "182" }
        #expect(bold?.style.bold == true)
        #expect(bold?.style.foreground == .rgb(153, 153, 153))

        let link = lines[4].runs
        #expect(link[0] == TermRun("link", TermStyle(foreground: .palette(12), link: true)))
        #expect(link[1] == TermRun(" after", TermStyle()))

        let last = lines[5].runs
        #expect(last[0].style.faint)
        let bg = last.first { $0.text == "bg" }
        #expect(bg?.style == TermStyle(foreground: .rgb(1, 2, 3), background: .rgb(4, 5, 6), italic: true))
    }

    @Test func mergesNeighbouringRunsOfOneStyle() {
        let html = #"<div style="display: inline;color: rgb(1, 1, 1);">a</div><div style="display: inline;color: rgb(1, 1, 1);">b</div>c"#
        let runs = TerminalHTML.parse(html)[0].runs
        #expect(runs == [TermRun("ab", TermStyle(foreground: .rgb(1, 1, 1))), TermRun("c")])
    }

    @Test func dropsTheCutFirstLineOfATail() {
        let html = #"line="display: inline;">cut off</div>"# + "\nwhole line\nlast"
        #expect(TerminalHTML.parse(html, partial: true).map(\.text) == ["whole line", "last"])
    }

    @Test func toleratesBrokenMarkup() {
        #expect(TerminalHTML.parse("a < b &unknown; &#99999999; </div></div>x").map(\.text) == ["a x"])
        #expect(TerminalHTML.parse("plain &unknown; text").map(\.text) == ["plain &unknown; text"])
    }

    @Test func screenKeepsTheLastRows() {
        let html = (1...10).map { "line \($0)" }.joined(separator: "\n")
        let screen = TerminalScreen(html: html, columns: 80, rows: 3)
        #expect(screen.texts == ["line 8", "line 9", "line 10"])
    }

    @Test func parsesScreensOutput() throws {
        let json = #"""
        [{"block_id":"block:1","rows":2,"columns":100,"html":"a\nb\nc"},
         {"block_id":"block:2"},
         {"block_id":"block:3","rows":5,"columns":80,"html":"x>cut\nkept","partial":true}]
        """#
        let screens = try RexParser.parseScreens(Data(json.utf8))
        #expect(screens["block:1"]?.texts == ["b", "c"])
        #expect(screens["block:1"]?.columns == 100)
        #expect(screens["block:2"] == nil)
        #expect(screens["block:3"]?.texts == ["kept"])
        #expect(screens["block:1"]?.inFront(record: "") == false)
    }

    @Test func knowsWhetherTheAgentIsInFront() throws {
        let json = #"""
        [{"block_id":"b1","rows":2,"columns":80,"html":"x","foreground_pid":42,"owners":[{"id":"","pid":42}]},
         {"block_id":"b2","rows":2,"columns":80,"html":"x","foreground_pid":7,"owners":[{"id":"","pid":42}]},
         {"block_id":"b3","rows":2,"columns":80,"html":"x","owners":{}}]
        """#
        let screens = try RexParser.parseScreens(Data(json.utf8))
        #expect(screens["b1"]?.inFront(record: "") == true)
        #expect(screens["b2"]?.inFront(record: "") == false)   // the agent exited; a shell is in front
        #expect(screens["b3"]?.inFront(record: "") == false)   // unknown counts as no
    }

    /// Two agents reported status in one terminal; only the one in front
    /// gets keys, even though the other's prompt may look the same.
    @Test func onlyTheRecordWhoseProcessIsInFrontGetsKeys() throws {
        let json = #"""
        [{"block_id":"b1","rows":2,"columns":80,"html":"x","foreground_pid":7,
          "owners":[{"id":"","pid":42},{"id":"build","pid":7}]}]
        """#
        let screen = try #require(try RexParser.parseScreens(Data(json.utf8))["b1"])
        #expect(screen.inFront(record: "build"))
        #expect(!screen.inFront(record: ""))
        #expect(!screen.inFront(record: "other"))
        #expect(screen.recordInFront == "build")
    }

    /// One agent left the pane and another started in it, both reporting
    /// the root record: an answer meant for the first doesn't go to the second.
    @Test func anAnswerIsForTheProcessThatWasSeen() {
        let seen = TerminalScreen(lines: [], columns: 80, rows: 2, foregroundPID: 41, owners: ["": 41])
        let now = TerminalScreen(lines: [], columns: 80, rows: 2, foregroundPID: 42, owners: ["": 42])
        let owner = seen.owners[""]
        #expect(seen.inFront(record: "", owner: owner))
        #expect(now.inFront(record: ""))
        #expect(!now.inFront(record: "", owner: owner))
        #expect(!now.inFront(record: "", owner: nil))
    }

    /// Typing checks the process in the same script, before any key.
    @Test func inputChecksTheProcessBeforeTyping() throws {
        let target = ScreenTarget(sessionID: "session:1", blockID: "block:1")
        let script = try #require(RexScripts.input(.keys(["down", "enter"]), to: target, record: "build", owner: 42))
        #expect(script.contains(#"local record, owner = "build", 42"#))
        let check = try #require(script.range(of: "if front ~= owner then"))
        let firstKey = try #require(script.range(of: #"key("arrow_down", "")"#))
        #expect(check.upperBound < firstKey.lowerBound)
        #expect(script.contains(#"key("enter", "")"#))
        let open = try #require(RexScripts.input(.keys([QueuedQuestions.openKey]), to: target, record: "", owner: 42))
        #expect(open.contains(#"key("arrow_left", "shift")"#))

        #expect(RexScripts.input(.keys(["tab"]), to: target, record: "", owner: 42) == nil)
        #expect(RexScripts.input(.keys([]), to: target, record: "", owner: 42) == nil)
        #expect(RexScripts.input(.text(""), to: target, record: "", owner: 42) == nil)
        #expect(RexScripts.input(.text("x"), to: ScreenTarget(sessionID: "s\"", blockID: "b"), record: "", owner: 42) == nil)
    }

    /// Text and record ids go into the script as escaped strings, so nothing
    /// in them can end the string or run as Lua.
    @Test func inputTextIsEscaped() throws {
        let text = #"he said "hi" \ 你好 ]] end"#
        let script = try #require(RexScripts.input(.text(text), to: ScreenTarget(sessionID: "s", blockID: "b"), record: #"x"y"#, owner: 1))
        #expect(script.contains(#"data = "he said \034hi\034 \092 \228\189\160\229\165\189 ]] end""#))
        #expect(script.contains(#"local record, owner = "x\034y", 1"#))
        #expect(RexScripts.lua("a\nb") == #""a\010b""#)
    }

    @Test func parsesInputResults() {
        #expect(RexParser.parseInputResult(Data(#"{"result":"sent"}"#.utf8)) == .sent)
        #expect(RexParser.parseInputResult(Data(#"{"result":"not_in_front"}"#.utf8)) == .notInFront)
        #expect(RexParser.parseInputResult(Data(#"{"result":"changed"}"#.utf8)) == .changed)
        #expect(RexParser.parseInputResult(Data(#"{"result":"odd"}"#.utf8)) == nil)
        #expect(RexParser.parseInputResult(Data("[]".utf8)) == nil)
    }

    /// Picking the record to answer when none is named: the root among the
    /// ones in front (Claude Code's background agents share its process),
    /// else the only one.
    @Test func picksTheRecordInFront() {
        func screen(_ owners: [String: Int]) -> TerminalScreen {
            TerminalScreen(lines: [], columns: 80, rows: 2, foregroundPID: 42, owners: owners)
        }
        #expect(screen(["build": 42]).recordInFront == "build")
        #expect(screen(["": 42, "bg1": 42]).recordInFront == "")
        #expect(screen(["a": 42, "b": 42]).recordInFront == nil)
        #expect(screen(["": 7]).recordInFront == nil)
        #expect(TerminalScreen(lines: [], columns: 80, rows: 2, owners: ["": 42]).recordInFront == nil)
    }

    @Test func unknownSizeKeepsABoundedTail() {
        let html = (1...1000).map { "line \($0)" }.joined(separator: "\n")
        let screen = TerminalScreen(html: html, columns: 80, rows: 0)
        #expect(screen.lines.count == TerminalScreen.fallbackRows)
        #expect(screen.texts.last == "line 1000")
    }
}

@Suite("Screen script")
struct ScreenScriptTests {
    @Test func validTargetsGoIntoTheScript() {
        let target = ScreenTarget(sessionID: "session:01a22a6d-de2d-72e2", blockID: "block:01a22a6d-de2d-73eb")
        #expect(target.isValid)
        let script = RexScripts.screens([target])
        #expect(script.contains(#"{ s = "session:01a22a6d-de2d-72e2", b = "block:01a22a6d-de2d-73eb" }"#))
    }

    @Test func onlyAWorkingAppsScreenCanBeAskedFor() throws {
        let target = ScreenTarget(sessionID: "session:01a2", blockID: "block:01a2")
        #expect(RexScripts.screens([target]).contains("local app = nil"))
        let script = RexScripts.screens([target], onlyWorking: "antigravity")
        #expect(script.contains(#"local app = "antigravity""#))
        // Checked before anything on the screen is asked for.
        let check = try #require(script.range(of: "if wanted(t) then"))
        let read = try #require(script.range(of: #""format""#))
        #expect(check.upperBound < read.lowerBound)
        // And again before it's handed over.
        #expect(script[read.upperBound...].contains("if wanted(t) then table.insert(out, entry) end"))
    }

    @Test func oddIDsAreLeftOut() {
        let bad = ScreenTarget(sessionID: "s\"; os.exit() --", blockID: "block:1")
        #expect(!bad.isValid)
        #expect(!RexScripts.screens([bad]).contains("os.exit"))
        #expect(!ScreenTarget(sessionID: "", blockID: "b").isValid)
        #expect(!ScreenTarget(sessionID: "s", blockID: "b c").isValid)
    }
}

// MARK: - Prompts

private let claudePermission = """
⏺ Bash(npm test -- webhooks/payment)
  ⎿  Running…

────────────────────────────────────────────────────────────────
 Bash command

   npm test -- webhooks/payment
   Run the payment webhook tests

 Do you want to proceed?
 ❯ 1. Yes
   2. Yes, and don't ask again for npm test commands in
      /Users/me/work/billing-api
   3. No, and tell Claude what to do differently (esc)

""".components(separatedBy: "\n")

@Suite("Choice prompts")
struct ChoicePromptTests {
    @Test func readsClaudeCodePermissionPrompt() throws {
        let prompt = try #require(ChoicePrompt.detect(in: claudePermission))
        #expect(prompt.question == "Do you want to proceed?")
        #expect(prompt.options.map(\.number) == [1, 2, 3])
        #expect(prompt.options[0].label == "Yes")
        #expect(prompt.options[1].label == "Yes, and don't ask again for npm test commands in /Users/me/work/billing-api")
        #expect(prompt.options[2].label == "No, and tell Claude what to do differently (esc)")
        #expect(prompt.selected == 0)
    }

    @Test func followsTheCursor() throws {
        var lines = claudePermission
        lines[10] = "   1. Yes"
        lines[11] = " ❯ 2. Yes, and don't ask again for npm test commands in"
        let prompt = try #require(ChoicePrompt.detect(in: lines))
        #expect(prompt.selected == 1)
        #expect(prompt.moves(to: 0) == ["up"])
        #expect(prompt.moves(to: 1) == [])
        #expect(prompt.moves(to: 2) == ["down"])
        // The identity ignores where the cursor is.
        #expect(prompt.identity == ChoicePrompt.detect(in: claudePermission)?.identity)
    }

    @Test func identityCoversWhatIsBeingApproved() throws {
        let first = try #require(ChoicePrompt.detect(in: claudePermission))
        #expect(first.context == ["Bash command", "npm test -- webhooks/payment", "Run the payment webhook tests"])
        var other = claudePermission
        other[6] = "   npm test -- webhooks/refunds"
        let second = try #require(ChoicePrompt.detect(in: other))
        // Same question, same options, different command: not the same prompt.
        #expect(first.question == second.question)
        #expect(first.options == second.options)
        #expect(first.identity != second.identity)
    }

    @Test func ignoresYourOwnNumberedMessageInTheTranscript() {
        // Claude Code shows what you typed with "> " in front.
        let lines = """
        > 1. Rename the handler
          2. Delete the old migrations

        ⏺ Which one should I start with?
        ────────────────────────────────
        ❯
        ────────────────────────────────
          ? for shortcuts
        """.components(separatedBy: "\n")
        #expect(ChoicePrompt.detect(in: lines) == nil)
    }

    @Test func ignoresAListWithTheInputBoxBelowIt() {
        let lines = """
        ⏺ Options:
        ❯ 1. Keep going
          2. Stop
        ────────
        ❯ continue with option 1
        ────────
        """.components(separatedBy: "\n")
        #expect(ChoicePrompt.detect(in: lines) == nil)
    }

    @Test func readsCodexApproval() throws {
        let lines = """
        Would you like to run the following command?

          $ npm run docs:build

        › 1. Yes, proceed (y)
          2. Yes, and don't ask again for this command (a)
          3. No, and tell Codex what to do differently (esc)

          Press enter to confirm or esc to cancel
        """.components(separatedBy: "\n")
        let prompt = try #require(ChoicePrompt.detect(in: lines))
        #expect(prompt.options.count == 3)
        #expect(prompt.options[0].label == "Yes, proceed (y)")
        #expect(prompt.selected == 0)
        #expect(prompt.question == "$ npm run docs:build")
    }

    @Test func readsAntigravityApproval() throws {
        var lines = """
        ○ Thought for 13.5s (Massive test suite execution succeeded)
        ● Edited 1 file (server-pr-body.md)
        ● Ran 2 commands (cd /Users/me/work ×2) (ctrl+o to expand)

        Command
        ┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄
        Reason: Creating a non-draft GitHub pull request publishes the PR.
        Requesting permission for:
          gh pr create --base dev --head feat/x

        Run this command?
        > 1. Yes, run command
          2. No, cancel

          ↑/↓ Navigate · tab Amend · ctrl+g edit/expand command
          esc to cancel
        """.components(separatedBy: "\n")
        let first = try #require(ChoicePrompt.detect(in: lines))
        #expect(first.question == "Run this command?")
        #expect(first.options.map(\.number) == [1, 2])
        #expect(first.options[0].label == "Yes, run command")
        #expect(first.options[1].label == "No, cancel")
        #expect(first.selected == 0)
        #expect(first.context == [
            "Reason: Creating a non-draft GitHub pull request publishes the PR.",
            "Requesting permission for:",
            "gh pr create --base dev --head feat/x",
        ])

        // Moving the ">" cursor to option 2 keeps the same prompt identity.
        lines[11] = "  1. Yes, run command"
        lines[12] = "> 2. No, cancel"
        let second = try #require(ChoicePrompt.detect(in: lines))
        #expect(second.selected == 1)
        #expect(second.identity == first.identity)
        #expect(first.moves(to: 1) == ["down"])
    }

    @Test func ignoresAsciiGreaterThanListWithoutPromptHint() {
        let lines = """
        > 1. Rename the handler
          2. Delete the old migrations

        Please log in to continue.
        """.components(separatedBy: "\n")
        #expect(ChoicePrompt.detect(in: lines) == nil)
    }

    @Test func readsAQuestionWhoseLastOptionIsUnderARule() throws {
        // Claude Code's questions: "Chat about this" sits under a rule.
        let lines = """
        ⏺ The fix is merged; one check is left.
        ────────────────────────────────
         ☐ Verify

        │ How should we check the counts on staging?

        ❯ 1. Run the sandbox scenario (Recommended)
             Once on this machine, with the nightly test account.
          2. Call the REST endpoint by hand
             Make a list, add an item, read both counts back.
          3. Skip for now
             Wait for tonight's run.
          4. Type something.
        ────────────────────────────────
          5. Chat about this

        Enter to select · ↑/↓ to navigate · Esc to cancel
        """.components(separatedBy: "\n")
        let prompt = try #require(ChoicePrompt.detect(in: lines))
        #expect(prompt.options.map(\.number) == [1, 2, 3, 4, 5])
        #expect(prompt.options[3].label == "Type something.")
        #expect(prompt.options[4].label == "Chat about this")
        #expect(prompt.selected == 0)
        #expect(prompt.moves(to: 4) == ["down", "down", "down", "down"])
        #expect(prompt.question == "How should we check the counts on staging?")
        #expect(prompt.context == ["☐ Verify"])
    }

    @Test func readsAllOfAWrappedQuestion() throws {
        let lines = """
        ────────────────────────────────
         ☐ Verify

        │ The counts differ on staging.
        │
        │ How should we check them before
        │ the release?

        ❯ 1. Run the sandbox scenario
          2. Skip for now

        Enter to select · ↑/↓ to navigate · Esc to cancel
        """.components(separatedBy: "\n")
        let prompt = try #require(ChoicePrompt.detect(in: lines))
        #expect(prompt.question == "The counts differ on staging.\nHow should we check them before the release?")
        #expect(prompt.context == ["☐ Verify"])
    }

    @Test func aRuleDoesNotJoinUnrelatedLists() {
        // The numbering has to go on across the rule.
        let lines = """
        ❯ 1. Keep going
          2. Stop
        ────────
          1. Something else
          2. And more
        """.components(separatedBy: "\n")
        #expect(ChoicePrompt.detect(in: lines) == nil)
    }

    @Test func ignoresNumberedListsWithoutACursor() {
        let lines = """
        ⏺ Here's the plan:
          1. Add the retry helper
          2. Wrap the Stripe call
          3. Run the tests

        ────────
        ❯
        ────────
        """.components(separatedBy: "\n")
        #expect(ChoicePrompt.detect(in: lines) == nil)
    }

    @Test func findsAPromptDrawnAtTheTopOfATallScreen() {
        let lines = claudePermission + Array(repeating: "", count: 60)
        #expect(ChoicePrompt.detect(in: lines)?.options.count == 3)
    }

    @Test func ignoresAPromptLeftHighInTheScrollback() {
        let lines = claudePermission + (1...12).map { "output line \($0)" }
        #expect(ChoicePrompt.detect(in: lines) == nil)
    }

    @Test func needsTwoOptionsFromOne() {
        #expect(ChoicePrompt.detect(in: ["❯ 1. fix the build"]) == nil)
        #expect(ChoicePrompt.detect(in: ["❯ 2. Yes", "  3. No"]) == nil)
        #expect(ChoicePrompt.detect(in: ["❯ 1. Yes", "❯ 2. No"]) == nil)
    }

    @Test func parsesOptionLines() {
        #expect(ChoicePrompt.optionLine(" ❯ 1. Yes")?.number == 1)
        #expect(ChoicePrompt.optionLine(" ❯ 1. Yes")?.cursor == true)
        #expect(ChoicePrompt.optionLine("   12) Twelve")?.label == "Twelve")
        #expect(ChoicePrompt.optionLine("   2. Yes")?.labelColumn == 6)
        #expect(ChoicePrompt.optionLine("1.5 million") == nil)
        #expect(ChoicePrompt.optionLine("123. too many digits") == nil)
        #expect(ChoicePrompt.optionLine("2.") == nil)
    }
}

@Suite("Reflowing a screen to fit")
struct ReflowTests {
    private func screen(_ lines: [TermLine]) -> TerminalScreen {
        TerminalScreen(lines: lines, columns: 216, rows: lines.count)
    }

    @Test func longLinesWrapAndKeepTheirStyle() {
        let red = TermStyle(foreground: .rgb(255, 0, 0))
        let line = TermLine([TermRun("abcdefgh"), TermRun("ijkl", red)])
        let out = screen([line]).reflowed(columns: 5, maxLines: 10)
        #expect(out.map(\.text) == ["abcde", "fghij", "kl"])
        #expect(out[1].runs == [TermRun("fgh"), TermRun("ij", red)])
        #expect(out[2].runs == [TermRun("kl", red)])
    }

    @Test func wrapsAtASpaceWhenThereIsOneLateEnough() {
        let out = screen([TermLine([TermRun("hello wonderful world")])]).reflowed(columns: 12, maxLines: 10)
        #expect(out.map(\.text) == ["hello ", "wonderful ", "world"])
    }

    @Test func wideCharactersTakeTwoColumns() {
        let out = screen([TermLine([TermRun("中文测试ab")])]).reflowed(columns: 5, maxLines: 10)
        #expect(out.map(\.text) == ["中文", "测试a", "b"])
    }

    @Test func rulesAreCutNotWrapped() {
        let rule = String(repeating: "─", count: 216)
        let out = screen([TermLine([TermRun(rule)]), TermLine([TermRun("> hi")])]).reflowed(columns: 40, maxLines: 10)
        #expect(out.map(\.text) == [String(repeating: "─", count: 40), "> hi"])
    }

    @Test func dropsTrailingSpacesAndBlankBottomAndKeepsTheLastLines() {
        let lines = (1...6).map { TermLine([TermRun("line \($0)   ")]) } + [TermLine([TermRun("    ")]), TermLine()]
        let out = screen(lines).reflowed(columns: 40, maxLines: 3)
        #expect(out.map(\.text) == ["line 4", "line 5", "line 6"])
    }
}
