import Foundation
import RexLightsCore

/// Reads the screens of working Antigravity agents to notice when one has
/// replied and left work running, which its status record doesn't tell. Only
/// runs while there are such agents and the person has turned it on.
@MainActor
final class AntigravityWatch {
    static let interval: TimeInterval = 2

    private let cli: (String?) -> RexCLI?
    /// Whether each pane (`Agent.id`) has left only background work running.
    private let report: ([String: Bool]) -> Void
    private var watched: [Agent] = []
    private var timer: Timer?
    /// Hosts being read: a slow one only holds up its own.
    private var inFlight: Set<String?> = []
    /// Panes that looked done in the last read. Reported once the next read
    /// agrees: right after a prompt is sent, the old footer may still show.
    private var unconfirmed: Set<String> = []

    init(cli: @escaping (String?) -> RexCLI?, report: @escaping ([String: Bool]) -> Void) {
        self.cli = cli
        self.report = report
    }

    /// Sets the agents to read, none to stop.
    func watch(_ agents: [Agent]) {
        watched = agents
        unconfirmed.formIntersection(agents.map(\.id))
        if agents.isEmpty {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { _ in
                MainActor.assumeIsolated { self.read() }
            }
        }
    }

    private func read() {
        for (host, agents) in Dictionary(grouping: watched, by: \.host) where !inFlight.contains(host) {
            guard let cli = cli(host) else { continue }
            inFlight.insert(host)
            Task {
                let screens = try? await ScreenFeed.read(agents.map(\.screenTarget), cli: cli)
                inFlight.remove(host)
                if let screens { take(screens, of: agents) }
            }
        }
    }

    /// - Parameter agents: the agents as they were when the read began.
    func take(_ screens: [String: TerminalScreen], of agents: [Agent]) {
        var readings: [String: Bool] = [:]
        for agent in agents {
            // Its record changed during the read: the screen may be older.
            guard watched.contains(where: { $0.id == agent.id && $0.updatedAt == agent.updatedAt }) else { continue }
            guard let screen = screens[agent.blockID], screen.inFront(record: agent.recordID),
                  let left = AntigravityScreen.leftWorkRunning(in: screen.texts)
            else {
                unconfirmed.remove(agent.id)
                continue
            }
            if !left {
                unconfirmed.remove(agent.id)
                readings[agent.id] = false
            } else if !unconfirmed.insert(agent.id).inserted {
                readings[agent.id] = true
            }
        }
        if !readings.isEmpty { report(readings) }
    }
}
