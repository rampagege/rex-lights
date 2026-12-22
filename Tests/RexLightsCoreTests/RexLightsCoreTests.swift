import Foundation
import Testing
@testable import RexLightsCore

private let session = "session:01a22a6d-de2d-72e2-b6e8-8695eb5091dd"
private let block = "block:01a22a6d-de2d-73eb-a5e2-c7739d352b73"

private func data(_ s: String) -> Data { Data(s.utf8) }

// Captured from `rex events --all --json` (rex 0.1.0-preview.25).
private let workingEvent = #"""
{"type":"session_event","payload":{"session_id":"session:01a22a6d-de2d-72e2-b6e8-8695eb5091dd","event":{"type":"block_event","payload":{"block_id":"block:01a22a6d-de2d-73eb-a5e2-c7739d352b73","creator_name":"com.superlogical.terminal","name":"program_status_changed","payload":{"id":"","record":{"state":"working","app":"claude-code","effective_app":"claude-code","msg":"Reading captured event samples","updated_at":"2026-11-30T22:34:11.130407+08:00","owner":{"pid":78249,"name":"2.1.332"}},"reason":"report"}}}}}
"""#

@Suite("Event parsing")
struct EventParsingTests {
    @Test func parsesProgramStatusChanged() throws {
        let event = RexParser.parseEvent(data(workingEvent))
        guard case let .statusChanged(sid, bid, record) = event else {
            Issue.record("expected statusChanged, got \(event)")
            return
        }
        #expect(sid == session)
        #expect(bid == block)
        #expect(record.id == "")
        #expect(record.state == .working)
        #expect(record.app == "claude-code")
        #expect(record.msg == "Reading captured event samples")
        let date = try #require(record.updatedAt)
        #expect(abs(date.timeIntervalSince1970 - 1_796_049_251.130) < 0.01)
    }

    @Test func parsesBlockedWithKindAndChildID() {
        let line = #"""
        {"type":"session_event","payload":{"session_id":"s1","event":{"type":"block_event","payload":{"block_id":"b1","name":"program_status_changed","payload":{"id":"build/test","record":{"state":"blocked","kind":"permission","progress":40,"msg":"Approve?"}}}}}}
        """#
        guard case let .statusChanged(_, _, record) = RexParser.parseEvent(data(line)) else {
            Issue.record("expected statusChanged")
            return
        }
        #expect(record.id == "build/test")
        #expect(record.state == .blocked)
        #expect(record.kind == .permission)
        #expect(record.progress == 40)
    }

    @Test func ignoresUnknownState() {
        let line = #"""
        {"type":"session_event","payload":{"session_id":"s1","event":{"type":"block_event","payload":{"block_id":"b1","name":"program_status_changed","payload":{"id":"","record":{"state":"sleeping"}}}}}}
        """#
        #expect(RexParser.parseEvent(data(line)) == .ignored)
    }

    @Test func parsesRemovedClosedTitleAndActiveWindow() {
        let removed = #"{"type":"session_event","payload":{"session_id":"s1","event":{"type":"block_event","payload":{"block_id":"b1","name":"program_status_removed","payload":{"ids":["","x"],"reason":"clear"}}}}}"#
        #expect(RexParser.parseEvent(data(removed)) == .statusRemoved(sessionID: "s1", blockID: "b1", ids: ["", "x"]))

        let closed = #"{"type":"session_event","payload":{"session_id":"s1","event":{"type":"block_closed","payload":{"block_id":"b1"}}}}"#
        #expect(RexParser.parseEvent(data(closed)) == .blockClosed(sessionID: "s1", blockID: "b1"))

        let title = #"{"type":"session_event","payload":{"session_id":"s1","event":{"type":"block_event","payload":{"block_id":"b1","name":"title_changed","payload":{"title":"✳ Fix login"}}}}}"#
        #expect(RexParser.parseEvent(data(title)) == .titleChanged(sessionID: "s1", blockID: "b1", title: "✳ Fix login"))

        let active = #"{"type":"session_event","payload":{"session_id":"s1","event":{"type":"active_window_changed","payload":{"window_id":"w2"}}}}"#
        #expect(RexParser.parseEvent(data(active)) == .activeWindowChanged(sessionID: "s1", windowID: "w2"))
    }

    @Test func classifiesStructuralAndClientEvents() {
        let created = #"{"type":"session_created","payload":{"session":{"session_id":"s9","label":"work"}}}"#
        #expect(RexParser.parseEvent(data(created)) == .structural)

        let view = #"{"type":"session_event","payload":{"session_id":"s1","event":{"type":"session_view_changed","payload":{"revision":3}}}}"#
        #expect(RexParser.parseEvent(data(view)) == .structural)

        // Our own CLI calls connect clients; these must not trigger a resync loop.
        let joined = #"{"type":"client_joined","payload":{"client":{}}}"#
        #expect(RexParser.parseEvent(data(joined)) == .ignored)
        let connected = #"{"type":"session_event","payload":{"session_id":"s1","event":{"type":"client_connected","payload":{}}}}"#
        #expect(RexParser.parseEvent(data(connected)) == .ignored)

        #expect(RexParser.parseEvent(data("not json")) == .ignored)
    }

    @Test func parsesMicrosecondAndPlainDates() {
        #expect(RexParser.parseDate("2026-11-30T22:33:55.308144+08:00") != nil)
        #expect(RexParser.parseDate("2026-11-30T14:33:55Z") != nil)
        #expect(RexParser.parseDate("nonsense") == nil)
        #expect(RexParser.parseDate("2026-11-30T14:33:55.Z") == nil)
        #expect(RexParser.parseDate("2026-11-30T14:33:55.1x2Z") == nil)
    }

    /// Two updates within one millisecond keep their order.
    @Test func keepsMicroseconds() throws {
        let a = try #require(RexParser.parseDate("2026-11-30T22:33:55.308144+08:00"))
        let b = try #require(RexParser.parseDate("2026-11-30T22:33:55.308944+08:00"))
        #expect(a < b)
        #expect(abs(b.timeIntervalSince(a) - 0.0008) < 0.000_01)
        let whole = try #require(RexParser.parseDate("2026-11-30T14:33:55Z"))
        #expect(abs(a.timeIntervalSince(whole) - 0.308144) < 0.000_01)
        #expect(RexParser.parseDate("2026-11-30T14:33:55.5Z") == whole.addingTimeInterval(0.5))
    }

    @Test func cleansSpinnerGlyphsFromTitles() {
        #expect(RexParser.cleanTitle("✳ Fix login") == "Fix login")
        #expect(RexParser.cleanTitle("⠂ Clean up stale docs") == "Clean up stale docs")
        #expect(RexParser.cleanTitle("tmux-fix") == "tmux-fix")
        #expect(RexParser.cleanTitle("✳ ") == nil)
        #expect(RexParser.cleanTitle(nil) == nil)
    }
}

@Suite("Snapshot")
struct SnapshotTests {
    // Shape produced by RexScripts.snapshot; note Lua encodes empty lists as {}.
    static let json = #"""
    {"sessions":[
      {"session_id":"s1","label":"work","windows":[{"window_id":"w1","label":"Window 1","index":1},{"window_id":"w2","index":2}],
       "blocks":[
         {"block_id":"b2","window_id":"w2","title":"✳ Second","records":[{"state":"done","app":"claude-code","updated_at":"2026-11-30T22:21:27.077771+08:00"}]},
         {"block_id":"b1","window_id":"w1","title":"First","records":[{"state":"idle","app":"claude-code"}],"pwd":"file://Mac.lan/Users/me/code/store%20front"},
         {"block_id":"b3","window_id":"w1","title":"shell","records":{}}
       ]},
      {"session_id":"s2","label":"other","windows":{},"blocks":{}}
    ]}
    """#

    @Test func parsesSnapshotAndOrdersAgents() throws {
        let snap = try RexParser.parseSnapshot(data(Self.json))
        #expect(snap.sessions.map(\.id) == ["s1", "s2"])
        #expect(snap.windows.count == 2)
        #expect(snap.blocks.count == 3)

        var model = RexModel()
        model.apply(snapshot: snap)
        let agents = model.agents()
        #expect(agents.map(\.blockID) == ["b1", "b2"]) // b3 has no records
        #expect(agents[0].title == "First")
        #expect(agents[1].title == "Second")
        #expect(agents[1].windowIndex == 2)
        #expect(agents[1].sessionLabel == "work")
        #expect(agents[0].directory == "/Users/me/code/store front")
        #expect(agents[0].project == "store front")
        #expect(agents[1].project == nil)                 // no pwd
    }

    @Test func projectIsTheFolderNameButNotAHomeFolder() {
        func project(_ pwd: String?) -> String? {
            Agent(sessionID: "s", sessionLabel: "s", windowID: nil, windowIndex: nil, blockID: "b", recordID: "",
                  state: .idle, app: nil, title: "t", msg: nil, kind: nil, progress: nil, updatedAt: nil,
                  directory: RexParser.directory(fromPWD: pwd)).project
        }
        #expect(project("file://host/Users/me/sourcetree/rex-lights") == "rex-lights")
        #expect(project("/home/me/app") == "app")
        #expect(project("file://host/Users/me") == nil)
        #expect(project("/home/me/") == nil)
        #expect(project("/") == nil)
        #expect(project("/root") == nil)
        #expect(project("not a path") == nil)
        let named = Agent(sessionID: "s", sessionLabel: "Rex-lights", windowID: nil, windowIndex: nil, blockID: "b", recordID: "",
                          state: .idle, app: nil, title: "t", msg: nil, kind: nil, progress: nil, updatedAt: nil,
                          directory: "/Users/me/code/rex-lights")
        #expect(named.project == "rex-lights")
        #expect(named.projectBesidesSession == nil)
        #expect(project(nil) == nil)
    }

    @Test func snapshotKeepsNewerEventRecord() throws {
        var model = RexModel()
        let snap = try RexParser.parseSnapshot(data(Self.json))
        let newer = StatusRecord(state: .working, app: "claude-code",
                                 updatedAt: RexParser.parseDate("2026-11-30T23:00:00+08:00"))
        model.apply(snapshot: snap)
        model.apply(.statusChanged(sessionID: "s1", blockID: "b2", record: newer))
        // A snapshot taken before the event arrives must not roll it back.
        model.apply(snapshot: snap)
        #expect(model.blocks["b2"]?.records[""]?.state == .working)
    }
}

@Suite("Model events")
struct ModelEventTests {
    @Test func unknownBlockRequestsSnapshot() {
        var model = RexModel()
        let needs = model.apply(.statusChanged(sessionID: "s1", blockID: "b1", record: StatusRecord(state: .working)))
        #expect(needs)
        #expect(model.agents().count == 1)
    }

    @Test func removingParentRemovesChildren() {
        var model = RexModel()
        model.apply(.statusChanged(sessionID: "s1", blockID: "b1", record: StatusRecord(id: "", state: .working)))
        model.apply(.statusChanged(sessionID: "s1", blockID: "b1", record: StatusRecord(id: "build", state: .working)))
        model.apply(.statusChanged(sessionID: "s1", blockID: "b1", record: StatusRecord(id: "build/test", state: .blocked)))
        model.apply(.statusChanged(sessionID: "s1", blockID: "b1", record: StatusRecord(id: "builder", state: .working)))
        model.apply(.statusRemoved(sessionID: "s1", blockID: "b1", ids: ["build"]))
        #expect(Set(model.blocks["b1"]!.records.keys) == ["", "builder"])
    }

    @Test func blockClosedRemovesLights() {
        var model = RexModel()
        model.apply(.statusChanged(sessionID: "s1", blockID: "b1", record: StatusRecord(state: .working)))
        model.apply(.blockClosed(sessionID: "s1", blockID: "b1"))
        #expect(model.agents().isEmpty)
    }

    @Test func titleChangeUpdatesRootTitle() {
        var model = RexModel()
        model.apply(.statusChanged(sessionID: "s1", blockID: "b1", record: StatusRecord(state: .working)))
        model.apply(.titleChanged(sessionID: "s1", blockID: "b1", title: "⠐ Refactor auth"))
        #expect(model.agents().first?.title == "Refactor auth")
    }

    private func light(app: String, title: String, state: AgentState = .working, kind: BlockedKind? = nil) -> Agent? {
        var model = RexModel()
        model.apply(.statusChanged(sessionID: "s1", blockID: "b1", record: StatusRecord(state: state, app: app, kind: kind)))
        model.apply(.titleChanged(sessionID: "s1", blockID: "b1", title: title))
        return model.agents().first
    }

    @Test func codexQuestionsWhileWorkingNeedYou() {
        let shown = light(app: "codex", title: "[ ! ] Action Required | Weekly summary | app")
        #expect(shown?.state == .blocked)
        #expect(shown?.kind == .question)
        #expect(shown?.asksWhileWorking == true)
        #expect(shown?.title == "Weekly summary | app")
        // The mark blinks; the light must not change with it.
        #expect(light(app: "codex", title: "[ . ] Action Required | Weekly summary | app") == shown)
        #expect(light(app: "codex", title: "[ ! ] Action Required")?.title == "Session")
        // Answered: the title goes back and so does the light.
        #expect(light(app: "codex", title: "⠋ Weekly summary | app")?.state == .working)
    }

    @Test func actionRequiredKeepsWhatCodexReportsAndIgnoresOthers() {
        let approval = light(app: "codex", title: "[ ! ] Action Required | x", state: .blocked, kind: .permission)
        #expect(approval?.kind == .permission)
        #expect(approval?.asksWhileWorking == false)
        #expect(light(app: "codex", title: "Fix the Action Required banner")?.state == .working)
        #expect(light(app: "claude-code", title: "[ ! ] Action Required | x")?.state == .working)
    }
}

@Suite("Signal policy")
struct SignalPolicyTests {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let policy = SignalPolicy(freshDone: 1800, freshError: 7200)

    func agent(_ state: AgentState, ago: TimeInterval?) -> Agent {
        Agent(sessionID: "s", sessionLabel: "s", windowID: nil, windowIndex: nil, blockID: "b", recordID: "",
              state: state, app: nil, title: "t", msg: nil, kind: nil, progress: nil,
              updatedAt: ago.map { now.addingTimeInterval(-$0) })
    }

    @Test func mapsLiveStates() {
        #expect(policy.signal(for: agent(.blocked, ago: 99_999), now: now, acknowledgedAt: nil) == .needsYou)
        #expect(policy.signal(for: agent(.working, ago: 5), now: now, acknowledgedAt: nil) == .working)
        #expect(policy.signal(for: agent(.idle, ago: 5), now: now, acknowledgedAt: nil) == .resting)
    }

    @Test func freshDoneGlowsUntilSeenOrStale() {
        let fresh = agent(.done, ago: 60)
        #expect(policy.signal(for: fresh, now: now, acknowledgedAt: nil) == .finished)
        #expect(policy.signal(for: fresh, now: now, acknowledgedAt: fresh.updatedAt) == .resting)
        #expect(policy.signal(for: agent(.done, ago: 3600), now: now, acknowledgedAt: nil) == .resting)
    }

    @Test func newerResultAfterAcknowledgementGlowsAgain() {
        let fresh = agent(.done, ago: 10)
        let olderAck = now.addingTimeInterval(-100)
        #expect(policy.signal(for: fresh, now: now, acknowledgedAt: olderAck) == .finished)
    }

    @Test func errorsStayLongerThanDone() {
        #expect(policy.signal(for: agent(.error, ago: 3600), now: now, acknowledgedAt: nil) == .failed)
        #expect(policy.signal(for: agent(.error, ago: 8000), now: now, acknowledgedAt: nil) == .resting)
    }

    @Test func signalsSortByUrgency() {
        #expect([Signal.resting, .working, .needsYou, .finished].min() == .needsYou)
    }
}

@Suite("Presentation")
struct PresentationTests {
    @Test func lightsKeepMaxLengthUntilCrowded() {
        #expect(LEDSizing.length(count: 1, minLength: 8, maxLength: 20) == 20)
        #expect(LEDSizing.length(count: 8, minLength: 8, maxLength: 20) == 20)
        #expect(LEDSizing.length(count: 16, minLength: 8, maxLength: 20) == 10)
        #expect(LEDSizing.length(count: 100, minLength: 8, maxLength: 20) == 8)
    }

    @Test func minNeverExceedsMax() {
        #expect(LEDSizing.length(count: 50, minLength: 30, maxLength: 12) == 12)
    }

    func agent(_ title: String, _ state: AgentState, at t: TimeInterval) -> Agent {
        Agent(sessionID: "s", sessionLabel: "s", windowID: nil, windowIndex: nil, blockID: title, recordID: "",
              state: state, app: nil, title: title, msg: nil, kind: nil, progress: nil,
              updatedAt: Date(timeIntervalSince1970: t))
    }

    @Test func captionPrefersAgentsThatNeedYou() {
        let items: [(agent: Agent, signal: Signal)] = [
            (agent("a", .working, at: 10), .working),
            (agent("b", .blocked, at: 5), .needsYou),
            (agent("c", .idle, at: 50), .resting),
            (agent("d", .blocked, at: 7), .needsYou),
        ]
        #expect(CaptionPicker.candidates(items).map(\.title) == ["d", "b"])
    }

    @Test func captionOrdersByUrgencyThenRecency() {
        let items: [(agent: Agent, signal: Signal)] = [
            (agent("old-work", .working, at: 1), .working),
            (agent("done", .done, at: 9), .finished),
            (agent("new-work", .working, at: 5), .working),
            (agent("idle", .idle, at: 50), .resting),
        ]
        #expect(CaptionPicker.candidates(items).map(\.title) == ["new-work", "old-work", "done"])
    }
}

@Suite("Seen detection")
struct SeenTests {
    // Captured: Rex.app resizes a terminal each time it is shown, including on
    // session switches, which emit no active_window_changed.
    // Captured from session.transfer_window (what Rex.app does when a tab
    // moves to another session): each session reports the tab leaving or
    // arriving, then Rex picks that session's active tab by itself, whether
    // or not anyone is looking at the session.
    @Test func tabsLeavingOrArrivingAreTheirOwnEvent() {
        let closed = #"{"type":"session_event","payload":{"session_id":"s1","event":{"type":"window_closed","payload":{"window_id":"w1"}}}}"#
        #expect(RexParser.parseEvent(Data(closed.utf8)) == .windowsChanged(sessionID: "s1"))
        let created = #"{"type":"session_event","payload":{"session_id":"s2","event":{"type":"window_created","payload":{"window_id":"w1","label":"Window 1"}}}}"#
        #expect(RexParser.parseEvent(Data(created.utf8)) == .windowsChanged(sessionID: "s2"))

        var model = RexModel()
        let needsSnapshot = model.apply(.windowsChanged(sessionID: "s1"))
        #expect(needsSnapshot)
    }

    @Test func activeTabPickedByRexAfterATabLeftIsNotASwitch() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        var filter = TabSwitchFilter()
        #expect(filter.isPersonSwitching(sessionID: "s1", at: t0))
        filter.windowsChanged(sessionID: "s1", at: t0)
        #expect(!filter.isPersonSwitching(sessionID: "s1", at: t0.addingTimeInterval(0.05)))
        #expect(filter.isPersonSwitching(sessionID: "s2", at: t0.addingTimeInterval(0.05)))
        #expect(filter.isPersonSwitching(sessionID: "s1", at: t0.addingTimeInterval(TabSwitchFilter.quietPeriod + 0.01)))
    }

    @Test func resizeOfAMovedTerminalDoesNotPointAtItsOldTab() throws {
        var model = RexModel()
        let record = StatusRecord(id: "", state: .done)
        model.apply(snapshot: RexSnapshot(
            sessions: [SessionInfo(id: "s1", label: "old", order: 0)],
            windows: [WindowInfo(id: "w1", label: nil, index: 0)],
            blocks: [BlockInfo(id: "b1", sessionID: "s1", windowID: "w1", records: ["": record])]
        ))
        #expect(model.shownWindow(sessionID: "s1", blockID: "b1") == "w1")
        // The tab moved to s2 and the snapshot hasn't caught up yet.
        #expect(model.shownWindow(sessionID: "s2", blockID: "b1") == nil)
        #expect(model.shownWindow(sessionID: "s1", blockID: "nope") == nil)
    }

    @Test func sizeChangedMeansBlockIsShown() {
        let line = #"{"type":"session_event","payload":{"session_id":"s1","event":{"type":"block_event","payload":{"block_id":"b1","creator_name":"com.superlogical.terminal","name":"size_changed","payload":{"columns":216,"rows":89,"owner":"client:x"}}}}}"#
        #expect(RexParser.parseEvent(Data(line.utf8)) == .blockShown(sessionID: "s1", blockID: "b1"))
    }

    func agent(_ block: String, window: String?, _ state: AgentState) -> Agent {
        Agent(sessionID: "s", sessionLabel: "s", windowID: window, windowIndex: nil, blockID: block, recordID: "",
              state: state, app: nil, title: block, msg: nil, kind: nil, progress: nil, updatedAt: nil)
    }

    @Test func resultsInVisibleTabAreSeenWhileRexIsInFront() {
        let agents = [
            agent("a", window: "w1", .done),
            agent("b", window: "w1", .working),
            agent("c", window: "w2", .done),
            agent("d", window: "w1", .error),
        ]
        let seen = SeenRules.seen(agents: agents, visibleWindow: RexKey(host: nil, id: "w1"), rexIsFrontmost: true)
        #expect(seen.map(\.blockID) == ["a", "d"])
    }

    @Test func visibleWindowIncludesHost() {
        let local = agent("a", window: "w1", .done)
        var other = local
        other.host = "other"
        let seen = SeenRules.seen(agents: [local, other], visibleWindow: other.windowKey, rexIsFrontmost: true)
        #expect(seen == [other])
    }

    @Test func nothingIsSeenWhenRexIsBehindOrTabUnknown() {
        let agents = [agent("a", window: "w1", .done)]
        #expect(SeenRules.seen(agents: agents, visibleWindow: RexKey(host: nil, id: "w1"), rexIsFrontmost: false).isEmpty)
        #expect(SeenRules.seen(agents: agents, visibleWindow: nil, rexIsFrontmost: true).isEmpty)
    }
}

@Suite("Bar metrics")
struct BarMetricsTests {
    private let layout = BarLayout(ledMinLength: 8, ledMaxLength: 20, separators: true, caption: true, captionWidth: 240)

    @Test func defaultsMatchTheOriginalBar() {
        let m = layout.metrics
        #expect(m.ledHeight == 6)
        #expect(m.capsuleHeight == 18)
        #expect(m.glowPad == 8)
        #expect(m.glowRadius == 5)
        #expect(m.hPad == 9)
        #expect(m.ledGap == 5)
        #expect(m.sessionGap == 13)
        #expect(m.captionGap == 10)
        #expect(m.fontSize == 11)
    }

    @Test func scaleMultipliesEverything() {
        var big = layout
        big.scale = 1.5
        let a = layout.metrics, b = big.metrics
        for (x, y) in [(a.ledHeight, b.ledHeight), (a.capsuleHeight, b.capsuleHeight), (a.glowPad, b.glowPad),
                       (a.hPad, b.hPad), (a.ledGap, b.ledGap), (a.sessionGap, b.sessionGap), (a.fontSize, b.fontSize)] {
            #expect(abs(y - x * 1.5) < 0.0001)
        }
        #expect(big.ledLength(count: 3) == layout.ledLength(count: 3) * 1.5)
    }

    @Test func overviewButtonSitsInTheCapsuleEndCap() {
        for (led, scale) in [(6.0, 1.0), (16.0, 1.0), (3.0, 0.75), (6.0, 2.0)] {
            var l = layout
            l.ledHeight = led
            l.scale = scale
            l.overviewButton = true
            let m = l.metrics
            // A circle concentric with the round end of the capsule.
            #expect(abs(m.buttonSize + m.buttonInset * 2 - m.capsuleHeight) < 0.0001)
            #expect(m.buttonSize > 0 && m.buttonGap > 0)
        }
        #expect(!layout.overviewButton)
    }

    @Test func thickLightsGetATallerCapsuleAndRoomToGlow() {
        var thick = layout
        thick.ledHeight = 16
        let m = thick.metrics
        #expect(m.capsuleHeight == 28)
        #expect(m.capsuleHeight - m.ledHeight == 12, "6 pt above and below")
        #expect(m.glowPad >= m.glowRadius + 3)
        #expect(m.ledGap > layout.metrics.ledGap)

        var thin = layout
        thin.ledHeight = 3
        #expect(thin.metrics.capsuleHeight == 18, "never thinner than the caption needs")
    }
}

@Suite("Bar anchor")
struct BarAnchorTests {
    private let screen = CGRect(x: 0, y: 0, width: 2560, height: 1440)

    @Test func snapsNearCenterAndClassifiesRegions() {
        // Within ±12pt of screen center snaps to screenCenter.
        #expect(BarAnchor.from(frame: CGRect(x: 1160, y: 1389, width: 233, height: 45), screen: screen) == .screenCenter)
        // Left third pins left edge; right third pins right edge; off-center middle pins center.
        #expect(BarAnchor.from(frame: CGRect(x: 100, y: 1389, width: 200, height: 45), screen: screen) == .left(100))
        #expect(BarAnchor.from(frame: CGRect(x: 2100, y: 1389, width: 200, height: 45), screen: screen) == .right(2300))
        #expect(BarAnchor.from(frame: CGRect(x: 1400, y: 1389, width: 200, height: 45), screen: screen) == .center(1500))
    }

    @Test func neverDriftsAcrossOddAndEvenWidths() {
        let anchor = BarAnchor.screenCenter
        for width in [CGFloat(100), 133, 233, 471, 89, 233, 100] {
            let x = anchor.originX(forWidth: width, screen: screen)
            let midX = x + width / 2
            #expect(abs(midX - screen.midX) <= 0.5)
        }
        // Switching to a wider display keeps it centered on the new display.
        let wide = CGRect(x: 0, y: 0, width: 5120, height: 1440)
        #expect(anchor.originX(forWidth: 200, screen: wide) == 2460)
    }

    @Test func storageRoundTrips() {
        for anchor in [BarAnchor.screenCenter, .left(42.5), .center(1024), .right(2500)] {
            #expect(BarAnchor(stored: anchor.stored) == anchor)
        }
        #expect(BarAnchor(stored: "") == nil)
        #expect(BarAnchor(stored: "bogus:123") == nil)
    }
}

@Suite("Language")
struct LanguageTests {
    @Test func choiceOverridesSystem() {
        #expect(Lang.resolve(.system, systemIsChinese: true))
        #expect(!Lang.resolve(.system, systemIsChinese: false))
        #expect(!Lang.resolve(.english, systemIsChinese: true))
        #expect(Lang.resolve(.chinese, systemIsChinese: false))
    }
}

@Suite("Menu bar summary")
struct MenuBarSummaryTests {
    @Test func theMostUrgentStateGetsTheBadge() {
        let all: [Signal: Int] = [.needsYou: 2, .failed: 1, .finished: 4, .working: 3, .resting: 5]
        #expect(MenuBarSummary.icon(counts: all) == .init(lit: true, badge: .needsYou, count: 2))
        #expect(MenuBarSummary.icon(counts: [.failed: 1, .finished: 2]) == .init(lit: true, badge: .failed, count: 1))
        #expect(MenuBarSummary.icon(counts: [.finished: 2, .working: 1]) == .init(lit: true, badge: .finished, count: 2))
    }

    @Test func workingLightsUpWithoutABadge() {
        #expect(MenuBarSummary.icon(counts: [.working: 1, .resting: 11]) == .init(lit: true))
    }

    @Test func idleIsDim() {
        #expect(MenuBarSummary.icon(counts: [.resting: 11]) == .init(lit: false))
        #expect(MenuBarSummary.icon(counts: [:]) == .init(lit: false))
        #expect(MenuBarSummary.icon(counts: [.needsYou: 0, .resting: 1]) == .init(lit: false))
    }
}

@Suite("Sound choices")
struct SoundListTests {
    @Test func namesComeFromPlayableFiles() {
        let files = ["Glass.aiff", "notification.wav", ".DS_Store", "readme.txt", "Ping.AIFF", "Glass.caf", "a.mp3"]
        #expect(SoundList.names(from: files) == ["a", "Glass", "notification", "Ping"])
    }

    @Test func oldOnOffSettingsCarryOver() {
        // Never saved a sound: the old switch decides, with the sound it used to play.
        #expect(SoundList.migrated(stored: nil, legacyOn: nil, defaultOn: true, legacySound: "Glass") == "Glass")
        #expect(SoundList.migrated(stored: nil, legacyOn: false, defaultOn: true, legacySound: "Glass") == "")
        #expect(SoundList.migrated(stored: nil, legacyOn: true, defaultOn: false, legacySound: "Pop") == "Pop")
        #expect(SoundList.migrated(stored: nil, legacyOn: nil, defaultOn: false, legacySound: "Pop") == "")
        // A saved choice wins, "" (none) included.
        #expect(SoundList.migrated(stored: "", legacyOn: true, defaultOn: true, legacySound: "Glass") == "")
        #expect(SoundList.migrated(stored: "Hero", legacyOn: false, defaultOn: true, legacySound: "Glass") == "Hero")
    }
}

@Suite("Several Rex hosts")
struct HostTests {
    @Test func hostsListNamesOnlyOtherMachines() throws {
        let json = #"""
        {"home":{"label":"","endpoint":"unix:///x.sock","this_machine":true,"reached":true},
         "hosts":[{"host":{"endpoints":["https://mini.example.ts.net"],"label":"mac-mini","id":"host:1"},"from":"home","held":false},
                  {"host":{"endpoints":["https://b.example"],"label":"","id":"host:2"},"from":"home","held":false},
                  {"host":{"endpoints":["https://c.example"],"label":"mac-mini","id":"host:3"},"from":"home","held":false},
                  {"host":{"endpoints":["https://d.example"],"label":"studio","id":"host:4"},"from":"home","held":false}],
         "warnings":[]}
        """#
        #expect(try RexParser.parseHosts(Data(json.utf8)) == ["mac-mini", "studio"])
    }

    @Test func agentsKnowTheirHostAndStayDistinct() {
        var model = RexModel()
        model.apply(snapshot: RexSnapshot(
            sessions: [SessionInfo(id: "s1", label: "quiet-sierra", order: 0)],
            windows: [],
            blocks: [BlockInfo(id: "b1", sessionID: "s1", records: ["": StatusRecord(state: .done, app: "codex")])]
        ))
        let local = model.agents()
        let remote = model.agents(host: "mac-mini")
        #expect(local[0].host == nil)
        #expect(remote[0].host == "mac-mini")
        #expect(local[0].id != remote[0].id)
        #expect(local[0].sessionName == "quiet-sierra")
        #expect(remote[0].sessionName == "quiet-sierra · mac-mini")
    }

    @Test func screenTargetsCarryTheirHost() {
        let local = ScreenTarget(sessionID: "session:01a2", blockID: "block:01a2")
        let remote = ScreenTarget(sessionID: "session:01a2", blockID: "block:01a2", host: "mac-mini")
        #expect(local != remote)
        #expect(remote.isValid)
        #expect(!ScreenTarget(sessionID: "session:01a2", blockID: "block:01a2", host: "bad\nhost").isValid)
    }
}

@Suite("Alert priority")
struct AlertPriorityTests {
    @Test func firstLiveErrorCanAlertEvenWithoutAWorkingEvent() {
        #expect(SoundList.alert(previous: [:], current: ["a": .failed], needed: "A", failed: "B", finished: "C") == "B")
        #expect(SoundList.alert(previous: [:], current: ["a": .finished], needed: "A", failed: "B", finished: "C") == nil)
    }

    @Test func onlyFirstEnabledTransitionPlays() {
        let previous: [String: Signal] = ["a": .working, "b": .working, "c": .working]
        let current: [String: Signal] = ["a": .needsYou, "b": .failed, "c": .finished]
        #expect(SoundList.alert(previous: previous, current: current, needed: "A", failed: "B", finished: "C") == "A")
        #expect(SoundList.alert(previous: previous, current: current, needed: "", failed: "B", finished: "C") == "B")
        #expect(SoundList.alert(previous: previous, current: current, needed: "", failed: "", finished: "C") == "C")
        #expect(SoundList.alert(previous: current, current: current, needed: "A", failed: "B", finished: "C") == nil)
    }
}
