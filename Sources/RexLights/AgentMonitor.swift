import AppKit
import Observation
import RexLightsCore

/// Keeps the list of agents current: one snapshot on start, then
/// `rex events --all --json`, with a periodic snapshot as a safety net.
@MainActor
@Observable
final class AgentMonitor {
    enum Connection: Equatable {
        case starting
        case connected
        case offline(String)
        case missingCLI
    }

    private(set) var agents: [Agent] = []
    private(set) var connection: Connection = .starting
    private(set) var now = Date()
    /// Set when jumping to another session failed because Rex.app's Remote
    /// Control setting is off.
    private(set) var needsRemoteControl = false

    let settings: AppSettings

    @ObservationIgnored private var model = RexModel()
    @ObservationIgnored private var acknowledged: [String: Date] = [:]
    @ObservationIgnored private var signals: [String: Signal] = [:]
    @ObservationIgnored private var hasLoaded = false
    @ObservationIgnored private var cli: RexCLI?
    @ObservationIgnored private let stream = LineStreamProcess()
    @ObservationIgnored private var streamStartedAt = Date.distantPast
    @ObservationIgnored private var restartDelay: TimeInterval = 1
    @ObservationIgnored private var snapshotTask: Task<Void, Never>?
    @ObservationIgnored private var snapshotPending = false
    @ObservationIgnored private var timers: [Timer] = []
    @ObservationIgnored private var lastSound = Date.distantPast
    /// The tab Rex.app showed most recently, from `size_changed` and
    /// `active_window_changed`.
    @ObservationIgnored private var visibleWindowID: String?
    @ObservationIgnored private var tabSwitches = TabSwitchFilter()
    @ObservationIgnored private var activationObserver: NSObjectProtocol?

    private var policy: SignalPolicy {
        SignalPolicy(freshDone: settings.finishedMinutes * 60, freshError: max(settings.finishedMinutes * 60, 2 * 60 * 60))
    }
    @ObservationIgnored var onChange: [() -> Void] = []

    /// The `rex` command, once found.
    var rexCLI: RexCLI? { cli }

    init(settings: AppSettings) {
        self.settings = settings
    }

    // MARK: Derived state

    func signal(for agent: Agent) -> Signal {
        policy.signal(for: agent, now: now, acknowledgedAt: acknowledged[agent.id])
    }

    /// The agents the bar shows, honouring "show resting agents".
    var visibleAgents: [Agent] {
        settings.showResting ? agents : agents.filter { signal(for: $0) != .resting }
    }

    /// The most urgent signal among all agents.
    var overallSignal: Signal? {
        agents.map(signal(for:)).min()
    }

    var isOffline: Bool {
        switch connection {
        case .offline, .missingCLI: return true
        case .starting, .connected: return false
        }
    }

    /// The agent to jump to when the pet is clicked, if any is worth it.
    var mostUrgentAgent: Agent? {
        CaptionPicker.candidates(agents.map { (agent: $0, signal: signal(for: $0)) }).first
    }

    func count(_ signal: Signal) -> Int {
        agents.reduce(0) { $0 + (self.signal(for: $1) == signal ? 1 : 0) }
    }

    // MARK: Lifecycle

    func start() {
        Task { await connect() }

        let resync = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { _ in
            MainActor.assumeIsolated { self.requestSnapshot(after: 0) }
        }
        let tick = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            MainActor.assumeIsolated {
                self.now = Date()
                self.recompute()
            }
        }
        timers = [resync, tick]

        // Coming back to Rex means looking at the tab it shows.
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { self.recompute() }
        }
    }

    func stop() {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        timers.forEach { $0.invalidate() }
        timers = []
        stream.stop()
    }

    private func connect() async {
        let url = await Task.detached { RexCLI.locate() }.value
        guard let url else {
            connection = .missingCLI
            notify()
            try? await Task.sleep(for: .seconds(15))
            await connect()
            return
        }
        cli = RexCLI(executable: url)
        startStream()
        requestSnapshot(after: 0)
    }

    // MARK: Event stream

    private func startStream() {
        guard let cli else { return }
        do {
            try stream.start(
                executable: cli.executable,
                arguments: RexCLI.globalArgs + ["events", "--all", "--json"],
                onLine: { line in
                    let event = RexParser.parseEvent(line)
                    guard event != .ignored else { return }
                    // DispatchQueue.main keeps events in order.
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self.handle(event) }
                    }
                },
                onExit: { _ in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self.streamExited() }
                    }
                }
            )
            streamStartedAt = Date()
        } catch {
            streamExited()
        }
    }

    private func streamExited() {
        // A stream that ran for a while was healthy; restart quickly.
        if Date().timeIntervalSince(streamStartedAt) > 30 { restartDelay = 1 }
        let delay = restartDelay
        restartDelay = min(restartDelay * 2, 30)
        Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !self.stream.isRunning else { return }
            self.startStream()
            self.requestSnapshot(after: 0.2)
        }
    }

    private func handle(_ event: RexEvent) {
        switch event {
        case let .activeWindowChanged(sessionID, windowID):
            // After a tab closes or moves, Rex picks a new active tab in that
            // session even when nobody is looking at it: not a sign of anyone
            // looking at the tab (it would turn its results grey for good).
            if tabSwitches.isPersonSwitching(sessionID: sessionID, at: Date()) { windowShown(windowID) }
            return
        case let .windowsChanged(sessionID):
            tabSwitches.windowsChanged(sessionID: sessionID, at: Date())
        case let .blockShown(sessionID, blockID):
            // Rex.app resizes a terminal when it puts it on screen. Unlike
            // active_window_changed, this also fires on session switches. A
            // terminal whose tab just moved has its old tab on record until
            // the next snapshot; that tab isn't the one being looked at.
            if let windowID = model.shownWindow(sessionID: sessionID, blockID: blockID) {
                windowShown(windowID)
            } else if model.blocks[blockID] != nil {
                requestSnapshot(after: 0.4)
            }
            return
        default:
            break
        }
        if model.apply(event) {
            requestSnapshot(after: 0.4)
        }
        switch event {
        case .structural, .windowsChanged: break
        default: recompute()
        }
    }

    /// Showing a tab counts as looking at its results.
    private func windowShown(_ windowID: String) {
        visibleWindowID = windowID
        for agent in agents where agent.windowID == windowID {
            acknowledge(agent, notifyChange: false)
        }
        recompute()
    }

    private var rexIsFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.rexBundleID
    }

    static let rexBundleID = "com.superlogical.rex"

    // MARK: Snapshots

    /// Debounced: bursts of layout events lead to one snapshot.
    func requestSnapshot(after delay: TimeInterval) {
        if snapshotTask != nil {
            snapshotPending = true
            return
        }
        snapshotTask = Task {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            await takeSnapshot()
            snapshotTask = nil
            if snapshotPending {
                snapshotPending = false
                requestSnapshot(after: 0.4)
            }
        }
    }

    private func takeSnapshot() async {
        guard let cli else { return }
        do {
            let data = try await cli.run(["do", "-", "--json"], stdin: Data(RexScripts.snapshot.utf8), timeout: 8)
            let snapshot = try RexParser.parseSnapshot(data)
            model.apply(snapshot: snapshot)
            connection = .connected
            now = Date()
            recompute()
            hasLoaded = true
        } catch {
            model.clear()
            connection = .offline(error.localizedDescription)
            recompute()
        }
    }

    // MARK: Changes

    func recompute() {
        now = Date()
        let newAgents = model.agents()
        // A result that lands in the tab you're looking at is seen at once.
        for agent in SeenRules.seen(agents: newAgents, visibleWindowID: visibleWindowID, rexIsFrontmost: rexIsFrontmost) {
            acknowledged[agent.id] = agent.updatedAt ?? now
        }
        let policy = self.policy
        var newSignals: [String: Signal] = [:]
        for agent in newAgents {
            newSignals[agent.id] = policy.signal(for: agent, now: now, acknowledgedAt: acknowledged[agent.id])
        }

        if hasLoaded {
            let becameNeeded = newSignals.contains { id, s in s == .needsYou && signals[id] != .needsYou }
            let becameFinished = newSignals.contains { id, s in
                s == .finished && signals[id] != nil && signals[id] != .finished
            }
            if becameNeeded, !settings.neededSound.isEmpty {
                playSound(settings.neededSound)
            } else if becameFinished, !settings.finishedSound.isEmpty {
                playSound(settings.finishedSound)
            }
        }

        signals = newSignals
        agents = newAgents
        notify()
    }

    private func notify() {
        onChange.forEach { $0() }
    }

    private func playSound(_ name: String) {
        guard Date().timeIntervalSince(lastSound) > 3 else { return }
        lastSound = Date()
        NSSound(named: NSSound.Name(name))?.play()
    }

    // MARK: Actions

    func acknowledge(_ agent: Agent, notifyChange: Bool = true) {
        acknowledged[agent.id] = agent.updatedAt ?? now
        if notifyChange { recompute() }
    }

    func acknowledgeAll() {
        for agent in agents { acknowledged[agent.id] = agent.updatedAt ?? now }
        recompute()
    }

    /// Shows the agent's pane in Rex.
    func jump(to agent: Agent) {
        acknowledge(agent)
        guard let cli else { return }
        Task {
            // Focus the block inside its session (server side).
            _ = try? await cli.run(["focus", "-s", agent.sessionID, agent.blockID])

            // Ask the Mac app to show that session and tab.
            var args = ["do", "session.select", "session_id=\(agent.sessionID)"]
            if let windowID = agent.windowID { args.append("window_id=\(windowID)") }
            if let client = await macClientID(cli) { args = ["-C", client] + args }
            do {
                _ = try await cli.run(args)
                needsRemoteControl = false
            } catch {
                if error.localizedDescription.localizedCaseInsensitiveContains("Remote Control") {
                    needsRemoteControl = true
                    notify()
                }
            }
            activateRex()
        }
    }

    private func macClientID(_ cli: RexCLI) async -> String? {
        guard
            let data = try? await cli.run(["client", "ls", "--json"]),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let clients = obj["clients"] as? [[String: Any]]
        else { return nil }
        let mac = clients.first { client in
            let info = client["info"] as? [String: Any]
            return info?["kind"] as? String == "app" && info?["platform"] as? String == "macos"
        }
        return mac?["client_id"] as? String
    }

    private func activateRex() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.rexBundleID) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }
}
