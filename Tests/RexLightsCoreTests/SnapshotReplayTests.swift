import Foundation
import Testing
@testable import RexLightsCore

/// A snapshot is read over a second or more; events that arrive meanwhile
/// may be newer than what it read, so they're applied again on top of it.
@Suite("Snapshot replay")
struct SnapshotReplayTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func snapshot(_ records: [String: StatusRecord]) -> RexSnapshot {
        RexSnapshot(
            sessions: [SessionInfo(id: "s1", label: "Work", order: 0)],
            windows: [WindowInfo(id: "w1", label: nil, index: 1)],
            blocks: [BlockInfo(id: "b1", sessionID: "s1", windowID: "w1", records: records)]
        )
    }

    /// Taken while "old" was still there; meanwhile "old" went away and
    /// "new" arrived. The late snapshot mustn't bring "old" back or drop "new".
    @Test func eventsDuringASnapshotSurviveIt() throws {
        let old = StatusRecord(id: "old", state: .done, updatedAt: now)
        let new = StatusRecord(id: "new", state: .blocked, kind: .permission, updatedAt: now.addingTimeInterval(1))
        let taken = snapshot(["old": old])

        var model = RexModel()
        model.apply(snapshot: taken)
        let meanwhile: [RexEvent] = [
            .statusRemoved(sessionID: "s1", blockID: "b1", ids: ["old"]),
            .statusChanged(sessionID: "s1", blockID: "b1", record: new),
        ]
        for event in meanwhile { model.apply(event) }
        #expect(model.agents().map(\.recordID) == ["new"])

        // The late snapshot alone would undo both events.
        var plain = model
        plain.apply(snapshot: taken)
        #expect(plain.agents().map(\.recordID) == ["old"])

        let missing = model.apply(snapshot: taken, replaying: meanwhile)
        #expect(!missing)
        #expect(model.agents().map(\.recordID) == ["new"])
    }

    /// The snapshot read the record after an update that arrived meanwhile:
    /// replaying the older update mustn't take it back.
    @Test func anOlderUpdateDoesNotUndoTheSnapshot() {
        let done = StatusRecord(id: "", state: .done, updatedAt: now.addingTimeInterval(101))
        let working = StatusRecord(id: "", state: .working, updatedAt: now.addingTimeInterval(100))
        var model = RexModel()
        model.apply(snapshot: snapshot(["": done]), replaying: [
            .statusChanged(sessionID: "s1", blockID: "b1", record: working),
        ])
        #expect(model.agents().map(\.state) == [.done])

        // A newer one still wins.
        let blocked = StatusRecord(id: "", state: .blocked, kind: .permission, updatedAt: now.addingTimeInterval(102))
        model.apply(snapshot: snapshot(["": done]), replaying: [
            .statusChanged(sessionID: "s1", blockID: "b1", record: working),
            .statusChanged(sessionID: "s1", blockID: "b1", record: blocked),
        ])
        #expect(model.agents().map(\.state) == [.blocked])
    }

    @Test func aClosedTerminalStaysClosed() {
        var model = RexModel()
        let taken = snapshot(["": StatusRecord(id: "", state: .working, updatedAt: now)])
        model.apply(snapshot: taken, replaying: [.blockClosed(sessionID: "s1", blockID: "b1")])
        #expect(model.agents().isEmpty)
    }

    /// An event about a terminal the snapshot didn't see asks for another.
    @Test func anUnknownTerminalAsksForAnotherSnapshot() {
        var model = RexModel()
        let missing = model.apply(snapshot: snapshot([:]), replaying: [
            .statusChanged(sessionID: "s1", blockID: "b9", record: StatusRecord(id: "", state: .working, updatedAt: now)),
        ])
        #expect(missing)
        #expect(model.agents().map(\.blockID) == ["b9"])
    }

    @Test func onlyRecordChangesAreReplayed() {
        #expect(RexModel.changes(.titleChanged(sessionID: "s1", blockID: "b1", title: "x")))
        #expect(RexModel.changes(.blockClosed(sessionID: "s1", blockID: "b1")))
        #expect(!RexModel.changes(.structural))
        #expect(!RexModel.changes(.blockShown(sessionID: "s1", blockID: "b1")))
    }
}
