import AppKit
import RexLightsCore

/// Jumps to whoever needs you: agents waiting on you if any, otherwise failed
/// and just-finished ones, most recent first. Pressing again goes on to the
/// next one, so a few waiting agents can be gone through in turn.
@MainActor
final class JumpController {
    private let monitor: AgentMonitor
    private var lastID: String?

    init(monitor: AgentMonitor, settings: AppSettings) {
        self.monitor = monitor
        settings.jumpKey.action = { [weak self] in self?.jumpToNext() }
    }

    /// The agents worth jumping to, in turn.
    var waiting: [Agent] {
        CaptionPicker.candidates(monitor.agents.map { (agent: $0, signal: monitor.signal(for: $0)) })
            .filter { [.needsYou, .failed, .finished].contains(monitor.signal(for: $0)) }
    }

    func jumpToNext() {
        let agents = waiting
        guard !agents.isEmpty else {
            NSSound.beep()
            return
        }
        let next = lastID.flatMap { id in agents.firstIndex { $0.id == id } }
            .map { agents[($0 + 1) % agents.count] } ?? agents[0]
        lastID = next.id
        monitor.jump(to: next)
    }
}
