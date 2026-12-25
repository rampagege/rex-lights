import Foundation
import RexLightsCore
import Testing
@testable import RexLights

@MainActor
struct InteractionTests {
    @Test func hoverShowsTheWaitingReasonWithoutANumberedPrompt() throws {
        let record = StatusRecord(state: .blocked, app: "antigravity", msg: "Approve plan", kind: .permission)
        var model = RexModel()
        model.apply(.statusChanged(sessionID: "s", blockID: "b", record: record))
        var agent = try #require(model.agents().first)
        #expect(AgentText.waitingReason(agent) == (Lang.isChinese ? "请审阅计划（Approve plan）" : "Approve plan"))
        agent.state = .done
        #expect(AgentText.waitingReason(agent) == nil)
    }

    @Test func hoverKeepsOtherReasonsAndSkipsEmptyOrDuplicateText() throws {
        var agent = try #require(DemoScript.agents(at: 6, start: Date()).first { $0.state == .blocked })
        agent.kind = .question
        agent.msg = "  Which folder?\n"
        #expect(AgentText.waitingReason(agent) == "Which folder?")
        for message in [nil, "", "  \n", agent.title] {
            agent.msg = message
            #expect(AgentText.waitingReason(agent) == nil)
        }
    }

    @Test func previewKeysAreOptInAndSoundsPersist() throws {
        let name = "RexLightsTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.allowAnswers)
        #expect(!settings.hoverDigitKeys)
        #expect(settings.failedSound == "Basso")
        // Follows the finished sound until it's chosen.
        #expect(settings.backgroundSound == settings.finishedSound)
        settings.hoverDigitKeys = true
        settings.failedSound = ""
        settings.finishedSound = "Submarine"
        #expect(AppSettings(defaults: defaults).backgroundSound == "Submarine")
        settings.backgroundSound = ""
        let reopened = AppSettings(defaults: defaults)
        #expect(reopened.hoverDigitKeys)
        #expect(reopened.failedSound.isEmpty)
        #expect(reopened.finishedSound == "Submarine")
        #expect(reopened.backgroundSound.isEmpty)
    }

    /// Rex's events, from the snapshot to the sound: the light stays on
    /// working when only background work is left, and it's heard once.
    @Test(arguments: ["Tink", ""])
    func backgroundWorkLeftIsHeardOnce(sound: String) throws {
        let name = "RexLightsTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.finishedSound = "Pop"
        settings.backgroundSound = sound
        let monitor = AgentMonitor(settings: settings)
        var played: [String] = []
        monitor.player = { played.append($0) }
        let link = HostLink(host: nil, cli: RexCLI(executable: URL(fileURLWithPath: "/usr/bin/false")), monitor: monitor)
        monitor.links = [link]

        func record(_ id: String = "", _ msg: String? = nil) -> StatusRecord {
            StatusRecord(id: id, state: .working, app: "claude-code", msg: msg, updatedAt: Date())
        }
        func send(_ record: StatusRecord) {
            monitor.handle(.statusChanged(sessionID: "s", blockID: "b", record: record), from: link)
        }
        link.apply(snapshot: RexSnapshot(
            sessions: [SessionInfo(id: "s", label: "app", order: 0)],
            windows: [WindowInfo(id: "w", label: nil, index: 1)],
            blocks: [BlockInfo(id: "b", sessionID: "s", windowID: "w", records: ["": record("", "Running make")])]
        ))
        send(record("bm0spysp9"))
        #expect(played.isEmpty)
        send(record("", "1 shell still running"))
        #expect(played == (sound.isEmpty ? [] : [sound]))
        monitor.recompute()
        #expect(played.count == (sound.isEmpty ? 0 : 1))
        #expect(monitor.agents.map(monitor.signal(for:)) == [.working])
        #expect(monitor.count(.finished) == 0)
    }

    @Test func markAllOnlyAcknowledgesDisplayedResults() {
        let monitor = AgentMonitor(settings: AppSettings())
        monitor.startDemo(hold: 6)
        defer { monitor.stop() }
        let original = monitor.agents
        #expect(original.contains { $0.state == .blocked })
        #expect(original.contains { $0.state == .working })
        #expect(original.contains { $0.state == .done })
        monitor.acknowledgeAll()
        for var pane in original {
            let shouldBeSeen = pane.state == .done
            // A later failure with no timestamp reveals any stray watermark.
            pane.state = .error
            pane.updatedAt = nil
            #expect(monitor.signal(for: pane) == (shouldBeSeen ? .resting : .failed))
        }
    }

    @Test func onlySuccessfulSnapshotPrunesItsOwnClosedPanes() {
        let monitor = AgentMonitor(settings: AppSettings())
        let cli = RexCLI(executable: URL(fileURLWithPath: "/unused"))
        let remote = HostLink(host: "other", cli: cli, monitor: monitor)
        var local = DemoScript.agents(at: 14, start: Date().addingTimeInterval(-14))[0]
        local.updatedAt = nil
        var closed = local
        closed.host = remote.host
        var open = closed
        open.blockID = "kept"
        for agent in [local, closed, open] { monitor.acknowledge(agent) }
        monitor.linkUpdated(remote, first: false) // no connected snapshot yet
        #expect(monitor.signal(for: closed) == .resting)
        remote.apply(snapshot: RexSnapshot(sessions: [], windows: [], blocks: [
            BlockInfo(id: open.blockID, sessionID: open.sessionID)
        ]))
        #expect(monitor.signal(for: closed) == .finished)
        #expect(monitor.signal(for: open) == .resting)
        #expect(monitor.signal(for: local) == .resting)
    }

    @Test func tabSwitchOnOtherHostDoesNotAcknowledgeLocalResult() throws {
        let monitor = AgentMonitor(settings: AppSettings())
        monitor.startDemo(hold: 14)
        defer { monitor.stop() }
        let local = try #require(monitor.agents.first { $0.state == .error })
        let window = try #require(local.windowID)
        let cli = RexCLI(executable: URL(fileURLWithPath: "/unused"))
        let event = RexEvent.activeWindowChanged(sessionID: local.sessionID, windowID: window)
        monitor.handle(event, from: HostLink(host: "other", cli: cli, monitor: monitor))
        #expect(monitor.signal(for: local) == .failed)
        monitor.handle(event, from: HostLink(host: nil, cli: cli, monitor: monitor))
        #expect(monitor.signal(for: local) == .resting)
    }

    @Test func petClampsToVisibleAreaAfterDisplayRemoval() {
        let area = CGRect(x: -1200, y: 60, width: 1200, height: 840)
        let old = CGRect(x: 1500, y: -20, width: 100, height: 120)
        let expected = CGRect(x: -100, y: 60, width: 100, height: 120)
        #expect(ScreenFit.clamp(old, inside: area) == expected)
        #expect(ScreenFit.clamp(expected, inside: area) == expected)
    }

    @Test func keyboardShowsDistinctResultsWithRecipient() {
        let feedback = AnswerFeedback()
        let results: [ScreenFeed.SendResult] = [.sent, .changed, .agentNotInFront, .failed("offline")]
        let messages = results.compactMap { result -> String? in
            feedback.show(result, prefix: "checkout · 2 · ")
            return feedback.note?.text
        }
        #expect(Set(messages).count == results.count)
        #expect(messages.allSatisfy { $0.hasPrefix("checkout · 2 · ") })
    }

    @Test func hoverNeedsHalfASecondOnTheSamePrompt() {
        var keys = HoverDigits()
        let pane = RexKey(host: nil, id: "b")
        let first = HoverDigits.Target(pane: pane, record: "", owner: 42, prompt: "first")
        let start = ContinuousClock.now
        keys.update(first, now: start)
        keys.update(first, now: start + .milliseconds(499))
        #expect(keys.armed == nil)
        keys.update(first, now: start + .milliseconds(500))
        #expect(keys.armed == first)

        var now = start + .seconds(1)
        for target in [
            HoverDigits.Target(pane: pane, record: "", owner: 42, prompt: "second"),
            HoverDigits.Target(pane: pane, record: "", owner: 43, prompt: "second"),
            HoverDigits.Target(pane: pane, record: "child", owner: 43, prompt: "second"),
            HoverDigits.Target(pane: RexKey(host: "other", id: "b"), record: "child", owner: 43, prompt: "second")
        ] {
            keys.update(target, now: now)
            #expect(keys.armed == nil)
            now += .seconds(1)
            keys.update(target, now: now)
            #expect(keys.armed == target)
        }
        keys.update(nil, now: now)
        #expect(keys.armed == nil)
    }

    @Test func screenCacheKeepsHostsSeparateWhenWatchingAndDropping() async {
        let feed = ScreenFeed { _ in nil }
        feed.demoScreens = { target in
            TerminalScreen(lines: [TermLine([TermRun(target.host ?? "local")])], columns: 40, rows: 1)
        }
        let local = ScreenTarget(sessionID: "s", blockID: "b")
        let remote = ScreenTarget(sessionID: "s", blockID: "b", host: "other")
        let a = feed.watch([local])
        let b = feed.watch([remote])
        defer { feed.unwatch(b) }
        await feed.refresh()
        #expect(feed.screens[local.paneKey]?.texts == ["local"])
        #expect(feed.screens[remote.paneKey]?.texts == ["other"])
        feed.unwatch(a)
        #expect(feed.screens[local.paneKey] == nil)
        #expect(feed.screens[remote.paneKey]?.texts == ["other"])
    }

    @Test func urgencyOrderAndSessionsStayDistinct() throws {
        let monitor = AgentMonitor(settings: AppSettings())
        monitor.startDemo(hold: 14)
        defer { monitor.stop() }
        let order = monitor.urgencyOrder()
        let first = try #require(monitor.ordered(by: order).first)
        #expect(first.state == .error)
        monitor.acknowledgeAll()
        #expect(monitor.signal(for: first) == .resting)
        #expect(monitor.ordered(by: order).first?.id == first.id)
        var remote = first
        remote.host = "other"
        var local = first
        local.blockID = "another"
        let groups = AgentListView.groups([first, remote, local])
        #expect(groups.map(\.label) == [first.sessionName, remote.sessionName, local.sessionName])
        #expect(Set(groups.map(\.id)).count == 3)
        #expect(AgentListView.groups([first, local, remote]).map { $0.agents.count } == [2, 1])
    }
}
