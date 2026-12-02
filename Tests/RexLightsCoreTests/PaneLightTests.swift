import Foundation
import Testing
@testable import RexLightsCore

/// Claude Code reports each agent it runs in the background as one more
/// record in its own terminal, next to its root record. Captured 2026-12-02:
/// root (id "") working, plus id "a7f77c36f7d7c8966" titled
/// "/code-review Sources", same owner pid.
@Suite("One light per pane")
struct PaneLightTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let policy = SignalPolicy()

    private func lights(_ model: RexModel, acknowledged: Date? = nil) -> [Agent] {
        Agent.oneLightPerPane(model.agents()) { policy.signal(for: $0, now: now, acknowledgedAt: acknowledged) }
    }

    private func model(_ records: [String: StatusRecord], title: String? = "✳ Status bar for agents",
                       more: [BlockInfo] = []) -> RexModel {
        var model = RexModel()
        model.apply(snapshot: RexSnapshot(
            sessions: [SessionInfo(id: "s1", label: "Rex-lights", order: 0)],
            windows: [WindowInfo(id: "w1", label: nil, index: 1)],
            blocks: [BlockInfo(id: "b1", sessionID: "s1", windowID: "w1", terminalTitle: title, records: records)] + more
        ))
        return model
    }

    @Test func aBackgroundAgentSharesItsPanesLight() throws {
        let m = model([
            "": StatusRecord(id: "", state: .working, app: "claude-code", updatedAt: now.addingTimeInterval(-8)),
            "a7f77c36f7d7c8966": StatusRecord(id: "a7f77c36f7d7c8966", state: .working, app: "claude-code",
                                              title: "/code-review Sources", updatedAt: now),
        ])
        #expect(m.agents().count == 2) // the model still holds both records

        let all = lights(m)
        #expect(all.count == 1)
        let light = try #require(all.first)
        #expect(light.title == "Status bar for agents")
        #expect(light.recordID == "")
        // The leading "/" goes with the spinner glyphs, as in every title.
        #expect(light.background.map(\.title) == ["code-review Sources"])
        #expect(light.background.map(\.state) == [.working])
        #expect(light.background.map(\.signal) == [.working])
    }

    @Test func theMostUrgentRecordSetsTheState() throws {
        let m = model([
            "": StatusRecord(id: "", state: .working, msg: "Waiting for 1 background agent", updatedAt: now),
            "a1": StatusRecord(id: "a1", state: .blocked, title: "/code-review Sources", msg: "Allow Bash?",
                               kind: .permission, updatedAt: now.addingTimeInterval(-5)),
        ])
        let light = try #require(lights(m).first)
        #expect(light.state == .blocked)
        #expect(light.kind == .permission)
        #expect(light.msg == "Allow Bash?")
        #expect(light.updatedAt == now.addingTimeInterval(-5))
        // Still named after the pane, not the background agent.
        #expect(light.title == "Status bar for agents")
    }

    @Test func theRootLeadsOnATie() throws {
        let m = model([
            "": StatusRecord(id: "", state: .working, msg: "Reading Overview.swift", updatedAt: now.addingTimeInterval(-60)),
            "a1": StatusRecord(id: "a1", state: .working, title: "/code-review Sources", msg: "Grep", updatedAt: now),
        ])
        let light = try #require(lights(m).first)
        #expect(light.recordID == "")
        #expect(light.msg == "Reading Overview.swift")
    }

    @Test func anOldErrorDoesNotHideWork() throws {
        let m = model([
            "": StatusRecord(id: "", state: .working, updatedAt: now),
            "a1": StatusRecord(id: "a1", state: .error, title: "Old task", updatedAt: now.addingTimeInterval(-86_400)),
        ])
        let light = try #require(lights(m).first)
        #expect(light.state == .working)
        #expect(light.background.map(\.signal) == [.resting])
    }

    @Test func aBackgroundAgentWorkingKeepsAnIdleRootLit() throws {
        let m = model([
            "": StatusRecord(id: "", state: .idle, updatedAt: now.addingTimeInterval(-30)),
            "a1": StatusRecord(id: "a1", state: .working, title: "/code-review Sources", updatedAt: now),
        ])
        let light = try #require(lights(m).first)
        #expect(light.state == .working)
        #expect(light.title == "Status bar for agents")
    }

    @Test func theLightKeepsItsIDWhenTheLeadChanges() throws {
        let calm = model([
            "": StatusRecord(id: "", state: .working, updatedAt: now),
            "a1": StatusRecord(id: "a1", state: .working, updatedAt: now),
        ])
        let asking = model([
            "": StatusRecord(id: "", state: .working, updatedAt: now),
            "a1": StatusRecord(id: "a1", state: .blocked, kind: .question, updatedAt: now),
        ])
        let before = try #require(lights(calm).first)
        let after = try #require(lights(asking).first)
        #expect(after.recordID == "a1")
        #expect(before.id == after.id)
    }

    @Test func newestUpdateCoversEveryRecordInThePane() throws {
        let m = model([
            "": StatusRecord(id: "", state: .blocked, kind: .permission, updatedAt: now.addingTimeInterval(-120)),
            "a1": StatusRecord(id: "a1", state: .done, title: "/code-review Sources", updatedAt: now),
        ])
        let light = try #require(lights(m).first)
        #expect(light.updatedAt == now.addingTimeInterval(-120))
        #expect(light.newestUpdate == now)
    }

    @Test func withoutARootTheLeadNamesTheLight() throws {
        let m = model(["build": StatusRecord(id: "build", state: .working, updatedAt: now)], title: "zsh")
        let light = try #require(lights(m).first)
        #expect(light.title == "build")
        #expect(light.background.isEmpty)
    }

    @Test func panesStayApartAndInOrder() {
        let m = model(
            [
                "": StatusRecord(id: "", state: .working, updatedAt: now),
                "a1": StatusRecord(id: "a1", state: .working, title: "/code-review Sources", updatedAt: now),
            ],
            more: [BlockInfo(id: "b2", sessionID: "s1", windowID: "w1", terminalTitle: "Codex",
                             records: ["": StatusRecord(id: "", state: .idle, app: "codex", updatedAt: now)])]
        )
        let all = lights(m)
        #expect(all.map(\.blockID) == ["b1", "b2"])
        #expect(all[1].background.isEmpty)
    }

    @Test func aSingleRecordIsUnchanged() throws {
        let m = model(["": StatusRecord(id: "", state: .done, msg: "All set", updatedAt: now)])
        let record = try #require(m.agents().first)
        let light = try #require(lights(m).first)
        #expect(light == record)
        #expect(light.newestUpdate == now)
    }
}
