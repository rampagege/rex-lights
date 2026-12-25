import AppKit
import Observation
import RexLightsCore

/// Keeps the list of agents current, on this Mac and on every other Rex host
/// in `rex hosts`: for each, one snapshot on start, then `rex events --all
/// --json`, with a periodic snapshot as a safety net.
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
    /// This Mac's server; other hosts going away doesn't make the bar offline.
    private(set) var connection: Connection = .starting
    private(set) var now = Date()
    /// Set when jumping to another session failed because Rex.app's Remote
    /// Control setting is off.
    private(set) var needsRemoteControl = false

    let settings: AppSettings

    @ObservationIgnored private var acknowledged: [RexKey: Date] = [:]
    @ObservationIgnored private var signals: [String: Signal] = [:]
    @ObservationIgnored private var turns = BackgroundTurns()
    @ObservationIgnored private lazy var antigravity = AntigravityWatch(
        cli: { [weak self] in self?.cli(for: $0) },
        report: { [weak self] in self?.recompute(onlyIfChanged: true, screens: $0) }
    )
    @ObservationIgnored private var hasLoaded = false
    @ObservationIgnored private var cli: RexCLI?
    /// This Mac first, then the other hosts in `rex hosts` order.
    @ObservationIgnored var links: [HostLink] = []
    @ObservationIgnored private var timers: [Timer] = []
    @ObservationIgnored private var lastSound = Date.distantPast
    /// At most one sound in this many seconds.
    @ObservationIgnored var soundInterval: TimeInterval = 3
    /// Plays a sound by name.
    @ObservationIgnored var player: (String) -> Void = { NSSound(named: NSSound.Name($0))?.play() }
    /// The tab Rex.app showed most recently, from `size_changed` and
    /// `active_window_changed` on any host.
    @ObservationIgnored private var visibleWindow: RexKey?
    @ObservationIgnored private var activationObserver: NSObjectProtocol?
    /// The label of this Mac's Rex.app, which it also uses on other hosts.
    @ObservationIgnored private var appLabel: String?
    /// When the demo started (`--demo`): made-up agents instead of Rex.
    @ObservationIgnored private var demoStart: Date?
    /// A demo frozen at this second of the script, if any.
    @ObservationIgnored private var demoHold: TimeInterval?
    @ObservationIgnored private var refreshingHosts = false

    private var policy: SignalPolicy {
        SignalPolicy(freshDone: settings.finishedMinutes * 60, freshError: max(settings.finishedMinutes * 60, 2 * 60 * 60))
    }
    @ObservationIgnored var onChange: [() -> Void] = []
    /// Called when Rex refused to switch sessions (Remote Control is off),
    /// to tell the person right where they clicked.
    @ObservationIgnored var onRemoteControlRefused: (() -> Void)?

    /// The `rex` command for this Mac, once found.
    var rexCLI: RexCLI? { cli }

    /// The `rex` command for an agent's host (nil: this Mac).
    func cli(for host: String?) -> RexCLI? {
        guard let host else { return cli }
        return links.first { $0.host == host }?.cli
    }

    init(settings: AppSettings) {
        self.settings = settings
    }

    // MARK: Derived state

    func signal(for agent: Agent) -> Signal {
        policy.signal(for: agent, now: now, acknowledgedAt: acknowledged[agent.paneKey])
    }

    /// The agents the bar and the menu show, honouring "show resting agents".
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

    /// The bar's order, except that agents waiting on you come first, then
    /// failed ones: they're why you opened it.
    func urgencyOrder() -> [String] {
        func rank(_ agent: Agent) -> Int {
            switch signal(for: agent) {
            case .needsYou: return 0
            case .failed: return 1
            default: return 2
            }
        }
        return agents.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element.id)
    }

    /// The agents in `order`, ones that came later at the end (in the bar's order).
    func ordered(by order: [String]) -> [Agent] {
        let position = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return agents.enumerated()
            .sorted { (position[$0.element.id] ?? order.count + $0.offset, $0.offset) < (position[$1.element.id] ?? order.count + $1.offset, $1.offset) }
            .map(\.element)
    }

    // MARK: Lifecycle

    func start() {
        Task { await connect() }

        let resync = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { _ in
            MainActor.assumeIsolated { self.links.forEach { $0.requestSnapshot(after: 0) } }
        }
        let tick = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            MainActor.assumeIsolated {
                self.now = Date()
                self.recompute()
            }
        }
        // Hosts are added and removed in Rex.app; look again now and then.
        let hosts = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated { _ = Task { await self.refreshHosts() } }
        }
        timers = [resync, tick, hosts]

        // Coming back to Rex means looking at the tab it shows.
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { self.recompute() }
        }
    }

    /// Shows `DemoScript`'s made-up agents instead of connecting to Rex,
    /// for README recordings. No sounds, nothing sent anywhere. With `hold`,
    /// the script stays at that second.
    func startDemo(hold: TimeInterval? = nil) {
        // Held at second N: N seconds have passed, so times read "N sec. ago".
        let start = Date().addingTimeInterval(-(hold ?? 0))
        demoStart = start
        demoHold = hold
        connection = .connected
        recompute(silently: true)
        let tick = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated {
                if DemoScript.agents(at: hold ?? Date().timeIntervalSince(start), start: start) != self.agents {
                    self.recompute(silently: true)
                }
            }
        }
        timers = [tick]
    }

    func stop() {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        timers.forEach { $0.invalidate() }
        timers = []
        antigravity.watch([])
        links.forEach { $0.stop() }
    }

    private func connect() async {
        var found = await Task.detached { RexCLI.locate() }.value
        while found == nil {
            connection = .missingCLI
            notify()
            try? await Task.sleep(for: .seconds(15))
            found = await Task.detached { RexCLI.locate() }.value
        }
        guard let url = found else { return }
        let cli = RexCLI(executable: url)
        self.cli = cli
        let local = HostLink(host: nil, cli: cli, monitor: self)
        links = [local]
        local.start()
        await refreshHosts()
    }

    /// Connects to hosts added in Rex.app and lets go of removed ones.
    private func refreshHosts() async {
        // Two runs at once would each start a link for a new host.
        guard let cli, !refreshingHosts else { return }
        refreshingHosts = true
        defer { refreshingHosts = false }
        guard let data = try? await cli.run(["hosts", "--json"], timeout: 8),
              let labels = try? RexParser.parseHosts(data)
        else { return }
        let current = links.compactMap(\.host)
        guard labels != current else { return }
        var kept: [HostLink] = links.filter { $0.host == nil }
        for label in labels {
            if let existing = links.first(where: { $0.host == label }) {
                kept.append(existing)
            } else {
                var remote = cli
                remote.server = label
                let link = HostLink(host: label, cli: remote, monitor: self)
                kept.append(link)
                link.start()
            }
        }
        for link in links where link.host != nil && !labels.contains(link.host!) {
            link.stop()
            acknowledged = acknowledged.filter { $0.key.host != link.host }
            if visibleWindow?.host == link.host { visibleWindow = nil }
        }
        links = kept
        recompute()
    }

    // MARK: Events

    func handle(_ event: RexEvent, from link: HostLink) {
        switch event {
        case let .activeWindowChanged(sessionID, windowID):
            // After a tab closes or moves, Rex picks a new active tab in that
            // session even when nobody is looking at it: not a sign of anyone
            // looking at the tab (it would turn its results grey for good).
            if link.tabSwitches.isPersonSwitching(sessionID: sessionID, at: Date()) {
                windowShown(RexKey(host: link.host, id: windowID))
            }
            return
        case let .windowsChanged(sessionID):
            link.tabSwitches.windowsChanged(sessionID: sessionID, at: Date())
        case let .blockShown(sessionID, blockID):
            // Rex.app resizes a terminal when it puts it on screen. Unlike
            // active_window_changed, this also fires on session switches. A
            // terminal whose tab just moved has its old tab on record until
            // the next snapshot; that tab isn't the one being looked at.
            if let windowID = link.model.shownWindow(sessionID: sessionID, blockID: blockID) {
                windowShown(RexKey(host: link.host, id: windowID))
            } else if link.model.blocks[blockID] != nil {
                link.requestSnapshot(after: 0.4)
            }
            return
        default:
            break
        }
        if link.apply(event) {
            link.requestSnapshot(after: 0.4)
        }
        switch event {
        case .structural, .windowsChanged: break
        // Titles carry spinners that change several times a second but
        // clean up to the same text: redraw only when a light changed.
        default: recompute(onlyIfChanged: true)
        }
    }

    /// Showing a tab counts as looking at its results.
    private func windowShown(_ window: RexKey) {
        visibleWindow = window
        for agent in agents where agent.windowKey == window {
            acknowledge(agent, notifyChange: false)
        }
        recompute()
    }

    private var rexIsFrontmost: Bool { frontmostApp() == Self.rexBundleID }
    /// The bundle ID of the app in front.
    @ObservationIgnored var frontmostApp: () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }

    static let rexBundleID = "com.superlogical.rex"

    /// A host's snapshot arrived (or failed). What a host shows when it
    /// first connects isn't news: no sounds for it.
    func linkUpdated(_ link: HostLink, first: Bool) {
        if link.host == nil { connection = link.connection }
        // A failed read clears the model temporarily. Only a successful
        // snapshot can tell us which panes have actually gone away.
        if link.connection == .connected {
            acknowledged = acknowledged.filter { $0.key.host != link.host || link.model.blocks[$0.key.id] != nil }
        }
        now = Date()
        recompute(silently: first)
        if link.host == nil, link.connection == .connected { hasLoaded = true }
    }

    // MARK: Changes

    /// - Parameter onlyIfChanged: skip the redraw when every light and signal
    ///   is as before (times shown as "3 min. ago" still move on with the
    ///   30-second tick).
    /// - Parameter screens: what `antigravity` just read, by pane.
    func recompute(silently: Bool = false, onlyIfChanged: Bool = false, screens: [String: Bool] = [:]) {
        let now = Date()
        let records = demoStart.map { DemoScript.agents(at: demoHold ?? now.timeIntervalSince($0), start: $0) }
            ?? links.flatMap { $0.model.agents(host: $0.host) }
        // A result that lands in the tab you're looking at is seen at once.
        for record in SeenRules.seen(agents: records, visibleWindow: visibleWindow, rexIsFrontmost: rexIsFrontmost) {
            markSeen(record.paneKey, through: record.updatedAt ?? now)
        }
        let policy = self.policy
        let acknowledged = self.acknowledged
        // A pane's background agents share its light (they share its screen).
        let newAgents = Agent.oneLightPerPane(records) {
            policy.signal(for: $0, now: now, acknowledgedAt: acknowledged[$0.paneKey])
        }
        var newSignals: [String: Signal] = [:]
        for agent in newAgents {
            newSignals[agent.id] = policy.signal(for: agent, now: now, acknowledgedAt: acknowledged[agent.paneKey])
        }
        // Replied, with only background work left: the light stays on
        // working, so the signals don't tell. A tab being looked at is seen.
        let readsScreens = settings.readsAntigravity && !settings.backgroundSound.isEmpty && demoStart == nil
        antigravity.watch(readsScreens ? records.filter(BackgroundTurns.readsScreen) : [])
        let ended = turns.update(records, screens: readsScreens ? screens : nil)
        let turnEnded = newAgents.contains {
            ended.contains($0.id) && newSignals[$0.id] == .working
                && !SeenRules.isWatched($0, visibleWindow: visibleWindow, rexIsFrontmost: rexIsFrontmost)
        }
        if onlyIfChanged, !turnEnded, newAgents == agents, newSignals == signals { return }
        self.now = now

        if hasLoaded, !silently, let sound = SoundList.alert(
            previous: signals, current: newSignals, needed: settings.neededSound,
            failed: settings.failedSound, finished: settings.finishedSound,
            turnEnded: turnEnded, background: settings.backgroundSound
        ) {
            playSound(sound)
        }

        signals = newSignals
        agents = newAgents
        notify()
    }

    private func notify() {
        onChange.forEach { $0() }
    }

    private func playSound(_ name: String) {
        guard Date().timeIntervalSince(lastSound) > soundInterval else { return }
        lastSound = Date()
        player(name)
    }

    // MARK: Actions

    func acknowledge(_ agent: Agent, notifyChange: Bool = true) {
        markSeen(agent.paneKey, through: agent.newestUpdate ?? now)
        if notifyChange { recompute() }
    }

    func acknowledgeAll() {
        for agent in agents where signal(for: agent).isUnseenResult {
            acknowledge(agent, notifyChange: false)
        }
        recompute()
    }

    /// A pane's records count as seen up to `date`. Never moves back: one
    /// pane's records are seen one by one.
    private func markSeen(_ id: RexKey, through date: Date) {
        if let seen = acknowledged[id], seen >= date { return }
        acknowledged[id] = date
    }

    /// Shows the agent's pane in Rex, on whichever host it runs.
    func jump(to agent: Agent) {
        acknowledge(agent)
        guard let local = cli, let cli = cli(for: agent.host) else { return }
        Task {
            // Focus the block inside its session (server side).
            _ = try? await cli.run(["focus", "-s", agent.sessionID, agent.blockID])

            // Ask this Mac's Rex.app to show that session and tab. On another
            // host it's one of several app clients: the one with our label.
            var args = ["do", "session.select", "session_id=\(agent.sessionID)"]
            if let windowID = agent.windowID { args.append("window_id=\(windowID)") }
            if appLabel == nil { appLabel = await Self.appClients(local).first?.label }
            let clients = await Self.appClients(cli)
            let ours = clients.first { $0.label != nil && $0.label == appLabel } ?? (agent.host == nil ? clients.first : nil)
            if let client = ours?.id { args = ["-C", client] + args }
            do {
                _ = try await cli.run(args)
                needsRemoteControl = false
            } catch {
                if error.localizedDescription.localizedCaseInsensitiveContains("Remote Control") {
                    needsRemoteControl = true
                    notify()
                    onRemoteControlRefused?()
                }
            }
            activateRex()
        }
    }

    /// The Mac app clients connected to a server.
    private static func appClients(_ cli: RexCLI) async -> [(id: String, label: String?)] {
        guard
            let data = try? await cli.run(["client", "ls", "--json"]),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let clients = obj["clients"] as? [[String: Any]]
        else { return [] }
        return clients.compactMap { client in
            let info = client["info"] as? [String: Any]
            guard info?["kind"] as? String == "app", info?["platform"] as? String == "macos",
                  let id = client["client_id"] as? String
            else { return nil }
            return (id, info?["label"] as? String)
        }
    }

    /// Opens Rex's Settings at General, where Remote Control is. A URL, not
    /// a Rex action: actions are what Remote Control turns on.
    static func openRexSettings() {
        guard let url = URL(string: "rex://settings/general") else { return }
        NSWorkspace.shared.open(url)
    }

    private func activateRex() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.rexBundleID) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }
}

/// One Rex server: this Mac's or another host's. Mirrors it in a model, kept
/// current by an event stream and snapshots, and hands events to the monitor.
@MainActor
final class HostLink {
    /// As `rex hosts` labels it; nil for this Mac.
    let host: String?
    let cli: RexCLI
    var model = RexModel()
    private(set) var connection: AgentMonitor.Connection = .starting
    /// A snapshot has arrived at least once.
    private(set) var loaded = false
    var tabSwitches = TabSwitchFilter()

    private weak var monitor: AgentMonitor?
    private let stream = LineStreamProcess()
    private var streamStartedAt = Date.distantPast
    private var restartDelay: TimeInterval = 1
    private var snapshotTask: Task<Void, Never>?
    private var snapshotPending = false
    private var stopped = false
    /// Events applied while a snapshot is being taken. The snapshot may
    /// have read the server before they happened, so they're applied again
    /// on top of it. Nil when no snapshot is in flight.
    private var sinceSnapshot: [RexEvent]?

    init(host: String?, cli: RexCLI, monitor: AgentMonitor) {
        self.host = host
        self.cli = cli
        self.monitor = monitor
    }

    func start() {
        startStream()
        requestSnapshot(after: 0)
    }

    func stop() {
        stopped = true
        stream.stop()
        snapshotTask?.cancel()
    }

    private func startStream() {
        guard !stopped else { return }
        do {
            try stream.start(
                executable: cli.executable,
                arguments: RexCLI.globalArgs + cli.serverArgs + ["events", "--all", "--json"],
                onLine: { line in
                    let event = RexParser.parseEvent(line)
                    guard event != .ignored else { return }
                    // DispatchQueue.main keeps events in order.
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            guard !self.stopped else { return }
                            self.monitor?.handle(event, from: self)
                        }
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
        guard !stopped else { return }
        // A stream that ran for a while was healthy; restart quickly.
        if Date().timeIntervalSince(streamStartedAt) > 30 { restartDelay = 1 }
        let delay = restartDelay
        restartDelay = min(restartDelay * 2, 30)
        Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !self.stopped, !self.stream.isRunning else { return }
            self.startStream()
            self.requestSnapshot(after: 0.2)
        }
    }

    /// Debounced: bursts of layout events lead to one snapshot.
    func requestSnapshot(after delay: TimeInterval) {
        guard !stopped else { return }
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

    /// Applies an event to the model.
    /// - Returns: `true` when a fresh snapshot should be fetched.
    func apply(_ event: RexEvent) -> Bool {
        if RexModel.changes(event) { sinceSnapshot?.append(event) }
        return model.apply(event)
    }

    func apply(snapshot: RexSnapshot) {
        guard !stopped else { return }
        if model.apply(snapshot: snapshot, replaying: sinceSnapshot ?? []) { snapshotPending = true }
        connection = .connected
        let first = !loaded
        loaded = true
        monitor?.linkUpdated(self, first: first)
    }

    private func takeSnapshot() async {
        // Another host may be a network away.
        let timeout: TimeInterval = host == nil ? 8 : 15
        sinceSnapshot = []
        defer { sinceSnapshot = nil }
        do {
            let data = try await cli.run(["do", "-", "--json"], stdin: Data(RexScripts.snapshot.utf8), timeout: timeout)
            apply(snapshot: try RexParser.parseSnapshot(data))
        } catch {
            guard !stopped else { return }
            model.clear()
            connection = .offline(error.localizedDescription)
            // What it shows once back isn't news: no sounds for agents that
            // were waiting all along.
            loaded = false
            monitor?.linkUpdated(self, first: false)
        }
    }
}
