import AppKit
import Observation
import RexLightsCore

/// Keeps the screens of the terminals someone is looking at (a preview card,
/// the overview) current, and types into them.
///
/// Screens are read only while something watches them: once a second, all
/// watched terminals in one `rex do -`. Nothing is kept on disk, and screens
/// nobody watches are dropped.
@MainActor
@Observable
final class ScreenFeed {
    private(set) var screens: [RexKey: TerminalScreen] = [:]

    /// The `rex` command for a host (nil: this Mac).
    @ObservationIgnored private let cliProvider: @MainActor (String?) -> RexCLI?
    @ObservationIgnored private var watchers: [UUID: Set<ScreenTarget>] = [:]
    @ObservationIgnored private var timer: Timer?
    /// Hosts whose screens are being read: a slow host only holds up its own.
    @ObservationIgnored private var inFlight: Set<String?> = []
    @ObservationIgnored private var choosing: Set<RexKey> = []
    @ObservationIgnored private var forgetTask: Task<Void, Never>?
    /// When the screen shown for each block was read (the read's start), so
    /// a slow read never replaces a newer one.
    @ObservationIgnored private var readAt: [RexKey: Date] = [:]

    static let interval: TimeInterval = 1

    /// In demo mode (`--demo`), where screens come from instead of Rex.
    @ObservationIgnored var demoScreens: (@MainActor (ScreenTarget) -> TerminalScreen?)?

    init(cliProvider: @escaping @MainActor (String?) -> RexCLI?) {
        self.cliProvider = cliProvider
    }

    convenience init(monitor: AgentMonitor) {
        self.init { [weak monitor] host in monitor?.cli(for: host) }
    }

    // MARK: Watching

    func watch(_ targets: Set<ScreenTarget>) -> UUID {
        let token = UUID()
        watchers[token] = targets
        forgetTask?.cancel()
        // Show something at once, then keep it fresh.
        Task { await refresh() }
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { _ in
                MainActor.assumeIsolated {
                    _ = Task { await self.refresh() }
                }
            }
        }
        return token
    }

    func unwatch(_ token: UUID) {
        watchers[token] = nil
        guard watchers.isEmpty else {
            dropUnwatched()
            return
        }
        timer?.invalidate()
        timer = nil
        // Forget what was on screen once nobody has looked for a while (not
        // at once: moving from one light to the next shouldn't flash empty).
        forgetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self, self.watchers.isEmpty else { return }
            self.screens = [:]
            self.readAt = [:]
        }
    }

    private var watched: Set<ScreenTarget> {
        watchers.values.reduce(into: Set()) { $0.formUnion($1) }
    }

    /// Screens of terminals nobody watches would show stale content (with
    /// live buttons) the next time someone looks; drop them.
    private func dropUnwatched() {
        let blocks = Set(watched.map(\.paneKey))
        for id in screens.keys where !blocks.contains(id) {
            screens[id] = nil
            readAt[id] = nil
        }
    }

    func refresh() async {
        let targets = watched
        guard !targets.isEmpty else { return }
        if let demoScreens {
            let started = Date()
            for target in targets {
                if let screen = demoScreens(target) {
                    store([target.blockID: screen], host: target.host, readAt: started)
                }
            }
            return
        }
        // One `rex do` per host, all at once.
        let byHost = Dictionary(grouping: targets, by: \.host)
        await withTaskGroup(of: (String?, Date, [String: TerminalScreen]?).self) { group in
            for (host, hostTargets) in byHost where !inFlight.contains(host) {
                guard let cli = cliProvider(host) else { continue }
                inFlight.insert(host)
                group.addTask {
                    let started = Date()
                    return (host, started, try? await Self.read(hostTargets, cli: cli))
                }
            }
            for await (host, started, fresh) in group {
                inFlight.remove(host)
                if let fresh { store(fresh, host: host, readAt: started) }
            }
        }
    }

    private func store(_ fresh: [String: TerminalScreen], host: String?, readAt started: Date) {
        let blocks = Set(watched.map(\.paneKey))
        for (blockID, screen) in fresh {
            let key = RexKey(host: host, id: blockID)
            guard blocks.contains(key) else { continue }
            if let newer = readAt[key], newer > started { continue }
            readAt[key] = started
            if screens[key] != screen { screens[key] = screen }
        }
    }

    /// Runs off the main thread: the Lua read and the HTML parsing.
    nonisolated static func read(_ targets: [ScreenTarget], onlyWorking app: String? = nil, cli: RexCLI) async throws -> [String: TerminalScreen] {
        let script = RexScripts.screens(targets.sorted { $0.blockID < $1.blockID }, onlyWorking: app)
        let data = try await cli.run(["do", "-", "--json"], stdin: Data(script.utf8), timeout: 5)
        return try RexParser.parseScreens(data)
    }

    /// Reads one terminal now, bypassing the timer.
    func readNow(_ target: ScreenTarget) async -> TerminalScreen? {
        guard let cli = cliProvider(target.host) else { return nil }
        let started = Date()
        guard let screen = try? await Self.read([target], cli: cli)[target.blockID] else { return nil }
        store([target.blockID: screen], host: target.host, readAt: started)
        return screen
    }

    // MARK: Input

    enum SendResult: Equatable {
        case sent
        /// The screen no longer shows what the person answered; nothing (or
        /// only cursor moves) went out.
        case changed
        /// The agent isn't the program in front (it exited, or a shell or
        /// another program took over); nothing went out.
        case agentNotInFront
        /// The text was typed but Enter wasn't pressed: the screen didn't
        /// show it in the agent's input afterwards.
        case typedOnly
        /// The option takes typed text; the cursor is on it, nothing more.
        case needsText
        case failed(String)
    }

    /// Whether keys may go to `agent` on `screen`: the process that reported
    /// its record is in front, and it is `owner`, the one the person saw.
    /// Agents run one after another in a pane can share a record, so the
    /// record alone doesn't tell the one the answer was meant for.
    private static func check(_ screen: TerminalScreen, _ agent: Agent, owner: Int?) -> SendResult? {
        guard screen.inFront(record: agent.recordID) else { return .agentNotInFront }
        guard screen.inFront(record: agent.recordID, owner: owner) else { return .changed }
        return nil
    }

    /// Picks option `index` of a prompt the person saw, shown by process
    /// `owner`. The prompt is read again first and must still be the same
    /// one, with that process in front; the cursor is moved with arrow keys,
    /// checked, and only then Enter is pressed. Every key goes through
    /// `type`, which checks the process again as it types.
    func choose(_ index: Int, of seen: ChoicePrompt, agent: Agent, owner: Int?) async -> SendResult {
        let target = agent.screenTarget
        // Mouse and keyboard can target the same pane at once.
        guard choosing.insert(target.paneKey).inserted else { return .failed(L("Already sending", "正在发送")) }
        defer { choosing.remove(target.paneKey) }
        guard let cli = cliProvider(target.host), target.isValid else { return .failed(L("rex not found", "找不到 rex")) }
        guard let screen = await readNow(target) else { return .failed(L("Couldn't read the screen", "读不到画面")) }
        if let refused = Self.check(screen, agent, owner: owner) { return refused }
        guard let owner else { return .agentNotInFront }
        guard let prompt = ChoicePrompt.detect(in: screen.texts),
              prompt.identity == seen.identity,
              seen.options.indices.contains(index)
        else { return .changed }

        let moves = prompt.moves(to: index)
        do {
            if !moves.isEmpty {
                if let refused = try await type(.keys(moves), agent: agent, owner: owner, cli: cli) { return refused }
                // Let the program redraw, then make sure the cursor landed.
                var landed = false
                for _ in 0..<4 {
                    try? await Task.sleep(for: .milliseconds(120))
                    guard let after = await readNow(target), let now = ChoicePrompt.detect(in: after.texts) else { continue }
                    if now.identity != seen.identity || Self.check(after, agent, owner: owner) != nil { return .changed }
                    if now.selected == index { landed = true; break }
                }
                guard landed else { return .changed }
            }
            // Codex's "Other" is a text field: Enter does nothing until
            // something is written there.
            if agent.asksWhileWorking, index == seen.options.count - 1, seen.options[index].label == "Other" {
                await settle(target)
                return .needsText
            }
            // Only cursor moves went out if this is refused.
            if try await type(.keys(["enter"]), agent: agent, owner: owner, cli: cli) != nil { return .changed }
        } catch {
            return .failed(error.localizedDescription)
        }
        await settle(target)
        return .sent
    }

    /// Opens the questions Codex asked while working, so that they show as a
    /// prompt. Refused unless process `owner` is in front and the screen
    /// still lists them unopened: the key would do something else then.
    func openQuestions(agent: Agent, owner: Int?) async -> SendResult {
        let target = agent.screenTarget
        guard choosing.insert(target.paneKey).inserted else { return .failed(L("Already sending", "正在发送")) }
        defer { choosing.remove(target.paneKey) }
        guard let cli = cliProvider(target.host), target.isValid else { return .failed(L("rex not found", "找不到 rex")) }
        guard let screen = await readNow(target) else { return .failed(L("Couldn't read the screen", "读不到画面")) }
        if let refused = Self.check(screen, agent, owner: owner) { return refused }
        guard let owner else { return .agentNotInFront }
        // Opened in the terminal meanwhile: the prompt is there already.
        if ChoicePrompt.detect(in: screen.texts) != nil { return .sent }
        guard QueuedQuestions.count(in: screen.texts) != nil else { return .changed }
        do {
            if let refused = try await type(.keys([QueuedQuestions.openKey]), agent: agent, owner: owner, cli: cli) { return refused }
        } catch {
            return .failed(error.localizedDescription)
        }
        for _ in 0..<5 {
            try? await Task.sleep(for: .milliseconds(150))
            if let after = await readNow(target), ChoicePrompt.detect(in: after.texts) != nil { return .sent }
        }
        return .changed
    }

    /// Types a reply written for process `owner` and presses Enter. Refused
    /// unless the screen can be read, that process is in front and no
    /// choice is on screen (typed text would move or pick options there);
    /// Enter is only pressed once the text shows up in the agent's input and
    /// still no choice has appeared.
    func reply(_ text: String, agent: Agent, owner: Int?) async -> SendResult {
        let line = Self.cleanReply(text)
        guard !line.isEmpty else { return .failed(L("Nothing to send", "没有要发送的内容")) }
        let target = agent.screenTarget
        guard let cli = cliProvider(target.host), target.isValid else { return .failed(L("rex not found", "找不到 rex")) }
        guard let before = await readNow(target), !before.lines.isEmpty else {
            return .failed(L("Couldn't read the screen", "读不到画面"))
        }
        if let refused = Self.check(before, agent, owner: owner) { return refused }
        guard let owner else { return .agentNotInFront }
        guard ChoicePrompt.detect(in: before.texts) == nil else { return .changed }
        do {
            if let refused = try await type(.text(line), agent: agent, owner: owner, cli: cli) { return refused }
            // Agents treat a burst of typing like a paste; give them a moment
            // to show it, then check before submitting.
            var typed = false
            for _ in 0..<4 {
                try? await Task.sleep(for: .milliseconds(150))
                guard let after = await readNow(target) else { continue }
                guard Self.check(after, agent, owner: owner) == nil, ChoicePrompt.detect(in: after.texts) == nil else { return .typedOnly }
                if Self.shows(line, in: after) { typed = true; break }
            }
            guard typed else { return .typedOnly }
            if try await type(.keys(["enter"]), agent: agent, owner: owner, cli: cli) != nil { return .typedOnly }
        } catch {
            return .failed(error.localizedDescription)
        }
        await settle(target)
        return .sent
    }

    /// One line of printable text: control and format characters (Esc,
    /// Ctrl-C, Tab…) would act on the agent instead of being read by it.
    nonisolated static func cleanReply(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator:
                out.append(" ")
            default:
                out.append(scalar)
            }
        }
        return String(out).trimmingCharacters(in: .whitespaces)
    }

    /// The end of the typed text is on one of the last lines (the input box
    /// may wrap a long reply, so only its tail is looked for).
    private static func shows(_ line: String, in screen: TerminalScreen) -> Bool {
        let squash: (String) -> String = { $0.split(whereSeparator: \.isWhitespace).joined() }
        let tail = String(squash(line).suffix(16))
        guard !tail.isEmpty else { return false }
        return squash(screen.texts.suffix(12).joined()).contains(tail)
    }

    /// Types `input` for the agent if `owner` is still the process in front
    /// for its record. Rex takes input for a pane, not a process, so the
    /// check runs in the same script as the typing, right before it.
    /// - Returns: nil once typed, else why nothing was.
    private func type(_ input: TerminalInput, agent: Agent, owner: Int, cli: RexCLI) async throws -> SendResult? {
        guard let script = RexScripts.input(input, to: agent.screenTarget, record: agent.recordID, owner: owner) else {
            return .failed(L("Can't send that", "这个发不了"))
        }
        let output = try await cli.run(["do", "-", "--json"], stdin: Data(script.utf8))
        switch RexParser.parseInputResult(output) {
        case .sent: return nil
        case .notInFront: return .agentNotInFront
        case .changed: return .changed
        case nil: return .failed(L("Rex answered something unexpected", "Rex 返回了看不懂的结果"))
        }
    }

    /// Shows the result of an answer soon, without waiting for the timer.
    private func settle(_ target: ScreenTarget) async {
        try? await Task.sleep(for: .milliseconds(300))
        _ = await readNow(target)
    }
}
