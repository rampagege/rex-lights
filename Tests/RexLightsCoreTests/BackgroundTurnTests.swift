import Foundation
import Testing
@testable import RexLightsCore

/// Records captured 2026-12-25 from Claude Code 2.1.358, Codex 0.180.0 and
/// Antigravity 1.6.4, each asked to start background work and end its turn.
@Suite("Turns that end with background work still running")
struct BackgroundTurnTests {
    private func pane(_ root: StatusRecord?, _ others: [StatusRecord] = [], block: String = "b1") -> [Agent] {
        var records = Dictionary(uniqueKeysWithValues: others.map { ($0.id, $0) })
        if let root { records[""] = root }
        var model = RexModel()
        model.apply(snapshot: RexSnapshot(
            sessions: [SessionInfo(id: "s1", label: "app", order: 0)],
            windows: [WindowInfo(id: "w1", label: nil, index: 1)],
            blocks: [BlockInfo(id: block, sessionID: "s1", windowID: "w1", records: records)]
        ))
        return model.agents()
    }

    private func claude(_ state: AgentState, _ msg: String? = nil) -> StatusRecord {
        StatusRecord(state: state, app: "claude-code", msg: msg)
    }

    private let shell = StatusRecord(id: "bm0spysp9", state: .working, app: "claude-code", title: "Sleep 25 seconds in background")
    private let agent = StatusRecord(id: "af14dc1a0bc67d179", state: .working, app: "claude-code", title: "Run sleep 20 test")

    @Test func recognizesClaudesCounts() {
        for msg in [
            "1 shell still running", "2 shells still running", "1 monitor still running",
            "1 shell, 1 monitor still running", "2 shells, 1 background agent still running",
            "1 MCP task still running", "3 background dynamic workflows still running",
        ] { #expect(BackgroundTurns.countsBackgroundWork(msg), "\(msg)") }
    }

    @Test func leavesOtherMessagesAlone() {
        for msg in [
            "", "still running", "Running sleep 12 test", "Checking whether 1 shell still running",
            "1 shell still running?", "1 shell", "2 tests still running", "shell still running",
            "1 shell,, 1 monitor still running", "0 shells still running", "Waiting for 1 background agent",
        ] { #expect(!BackgroundTurns.countsBackgroundWork(msg), "\(msg)") }
    }

    /// Feeds one state of a pane after another; true where a turn ended.
    private func replay(_ steps: [(StatusRecord?, [StatusRecord])]) -> [Bool] {
        var turns = BackgroundTurns()
        return steps.map { turns.update(pane($0.0, $0.1)) == ["b1"] }
    }

    @Test func shellsLeftRunning() {
        let second = StatusRecord(id: "bm8gjici2", state: .working, app: "claude-code")
        #expect(replay([
            (claude(.working), []),
            (claude(.working, "Sleeping 35 seconds in background"), []),
            (claude(.working, "Sleeping 35 seconds in background"), [shell, second]),
            (claude(.working, "2 shells still running"), [shell, second]), // replied
            (claude(.working, "2 shells still running"), [shell, second]),
            (claude(.working), [shell, second]), // one ended and woke it
            (claude(.working), [second]),
            (claude(.working, "1 shell still running"), [second]), // replied
            (claude(.working), [second]),
            (claude(.working), []),
            (claude(.done), []), // the finished sound's turn
        ]) == [false, false, false, true, false, false, false, true, false, false, false])
    }

    @Test func aSubagentLeftRunning() {
        let another = StatusRecord(id: "a97a43b02cd47003d", state: .working, app: "claude-code")
        #expect(replay([
            (claude(.idle), []),
            (claude(.working), []),
            (claude(.working, "Running sleep 22"), []),
            (claude(.working, "Running sleep 22"), [agent, another]),
            (claude(.working), [agent, another]), // replied
            (claude(.working), [another]), // nothing in the root says it woke
            (claude(.working), []),
            (claude(.done), []),
        ]) == [false, false, false, false, true, false, false, false])
    }

    @Test func aClearedMessageNeedsASubagent() {
        #expect(replay([
            (claude(.working, "Reading a.swift"), [shell]),
            (claude(.working), [shell]),
        ]) == [false, false])
    }

    @Test func aSubagentThenAShell() {
        #expect(replay([
            (claude(.working, "Harness test sleep 12"), [agent, shell]),
            (claude(.working), [agent, shell]), // replied
            (claude(.working), [shell]),
            (claude(.working, "1 shell still running"), [shell]), // replied again
            (claude(.working), [shell]),
            (claude(.done), []),
        ]) == [false, true, false, true, false, false])
    }

    @Test func doneWithWorkLeft() {
        #expect(replay([
            (claude(.working, "Reading a.swift"), [shell]),
            (claude(.done), [shell]), // replied
            (claude(.done), [shell]),
            (claude(.working), [shell]),
            (claude(.done), [shell]), // replied
            (claude(.done), []),
        ]) == [false, true, false, false, true, false])
    }

    @Test func aPromptAnsweredWithWorkLeftIsNotAReply() {
        #expect(replay([
            (claude(.working, "Running make"), [agent]),
            (StatusRecord(state: .blocked, app: "claude-code", msg: "Allow Bash?", kind: .permission), [agent]),
            (claude(.working), [agent]),
            (claude(.working, "Running make"), [agent]),
            (claude(.idle), [agent]),
        ]) == [false, false, false, false, false])
    }

    @Test func waitingAllAlongIsNotNews() {
        #expect(replay([(claude(.working, "1 shell still running"), [shell])]) == [false])
        #expect(replay([(claude(.done), [shell]), (claude(.done), [shell])]) == [false, false])
        // A pane that went away (its host was offline) starts over.
        var turns = BackgroundTurns()
        _ = turns.update(pane(claude(.working, "Reading a.swift")))
        #expect(turns.update([]).isEmpty)
        #expect(turns.update(pane(claude(.working, "1 shell still running"), [shell])).isEmpty)
    }

    @Test func aBackgroundRecordAloneNeverCounts() {
        #expect(replay([(nil, [shell]), (nil, [StatusRecord(id: shell.id, state: .working, app: "claude-code", msg: "1 shell still running")])])
            == [false, false])
    }

    @Test func otherAgentsAreLeftAlone() {
        // Codex is done once it has replied; the finished sound covers it.
        let codex = [AgentState.idle, .working, .done].map { (StatusRecord(state: $0, app: "codex"), [StatusRecord]()) }
        #expect(replay(codex) == [false, false, false])
        // Antigravity's record is the same before and after it replies.
        #expect(replay([
            (StatusRecord(state: .working, app: "antigravity"), []),
            (StatusRecord(state: .working, app: "antigravity", title: "Run sleep 30"), []),
            (StatusRecord(state: .done, app: "antigravity", title: "Run sleep 30", msg: "DONE"), []),
        ]) == [false, false, false])
        // Another program may use the same words for something else.
        #expect(replay([
            (StatusRecord(state: .working, app: "codex", msg: "Reading"), []),
            (StatusRecord(state: .working, app: "codex", msg: "1 shell still running"), []),
        ]) == [false, false])
    }

    @Test func panesAreToldApart() {
        var turns = BackgroundTurns()
        let busy = pane(claude(.working, "Reading a.swift"), [shell], block: "b2")
        _ = turns.update(pane(claude(.working, "Reading a.swift"), [shell]) + busy)
        #expect(turns.update(pane(claude(.working, "1 shell still running"), [shell]) + busy) == ["b1"])
    }

    @Test func itsSoundComesLast() {
        func alert(_ current: Signal, ended: Bool = true, background: String = "D") -> String? {
            SoundList.alert(previous: ["a": .working, "b": .working], current: ["a": .working, "b": current],
                            needed: "A", failed: "B", finished: "C", turnEnded: ended, background: background)
        }
        #expect(alert(.working) == "D")
        #expect(alert(.finished) == "C")
        #expect(alert(.needsYou) == "A")
        #expect(alert(.working, background: "") == nil)
        #expect(alert(.working, ended: false) == nil)
    }
}
