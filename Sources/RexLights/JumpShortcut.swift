import AppKit
import Carbon.HIToolbox
import RexLightsCore

/// The system-wide shortcut that jumps to the agent that needs you. A few
/// fixed choices, like the overview's.
enum JumpShortcut: String, CaseIterable, Identifiable {
    case optionShiftGrave, controlOptionJ, optionCommandJ, off

    var id: String { rawValue }

    var label: String {
        switch self {
        case .optionShiftGrave: return "⌥⇧`"
        case .controlOptionJ: return "⌃⌥J"
        case .optionCommandJ: return "⌥⌘J"
        case .off: return L("Off", "关")
        }
    }

    /// Carbon key code and modifiers, or nil for off.
    var key: (code: UInt32, modifiers: UInt32)? {
        switch self {
        case .optionShiftGrave: return (UInt32(kVK_ANSI_Grave), UInt32(optionKey | shiftKey))
        case .controlOptionJ: return (UInt32(kVK_ANSI_J), UInt32(controlKey | optionKey))
        case .optionCommandJ: return (UInt32(kVK_ANSI_J), UInt32(optionKey | cmdKey))
        case .off: return nil
        }
    }

    /// For showing in a menu item.
    var menuKey: (key: String, modifiers: NSEvent.ModifierFlags)? {
        switch self {
        case .optionShiftGrave: return ("`", [.option, .shift])
        case .controlOptionJ: return ("j", [.control, .option])
        case .optionCommandJ: return ("j", [.option, .command])
        case .off: return nil
        }
    }
}

/// Jumps to whoever needs you: agents waiting on you if any, otherwise failed
/// and just-finished ones, most recent first. Pressing again goes on to the
/// next one, so a few waiting agents can be gone through in turn.
@MainActor
final class JumpController {
    private let monitor: AgentMonitor
    private let settings: AppSettings
    private let hotKey = GlobalHotKey(id: 2)
    private var registered: JumpShortcut?
    private var lastID: String?

    init(monitor: AgentMonitor, settings: AppSettings) {
        self.monitor = monitor
        self.settings = settings
        hotKey.action = { [weak self] in self?.jumpToNext() }
        apply()
    }

    /// Registers the shortcut picked in Settings; says so in Settings when
    /// another app already has it. One that failed is tried again on the
    /// next settings change: the other app may have let go of it.
    func apply() {
        let wanted = settings.jumpShortcut
        guard wanted != registered else { return }
        hotKey.unregister()
        registered = nil
        guard let key = wanted.key else {
            registered = wanted
            settings.jumpShortcutProblem = nil
            return
        }
        let status = hotKey.register(keyCode: key.code, modifiers: key.modifiers)
        if status == noErr { registered = wanted }
        settings.jumpShortcutProblem = status == noErr ? nil : L(
            "\(wanted.label) is taken by another app (error \(status)). Pick another one.",
            "\(wanted.label) 被别的 app 占用了（错误 \(status)），换一个吧。"
        )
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
