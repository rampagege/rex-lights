import AppKit
import RexLightsCore
import SwiftUI

/// Colors and words for each signal, shared by the bar, menu and popover.
enum Palette {
    static func nsColor(_ signal: Signal, state: AgentState? = nil) -> NSColor {
        switch signal {
        case .needsYou: return NSColor(srgbRed: 1.00, green: 0.69, blue: 0.13, alpha: 1)
        case .failed: return NSColor(srgbRed: 1.00, green: 0.27, blue: 0.23, alpha: 1)
        case .working: return NSColor(srgbRed: 0.25, green: 0.62, blue: 1.00, alpha: 1)
        case .finished: return NSColor(srgbRed: 0.20, green: 0.84, blue: 0.36, alpha: 1)
        case .resting:
            // Seen results and idle agents look the same: color means "look
            // here", grey means nothing to do. The words still say which.
            return NSColor(white: 1, alpha: 0.30)
        }
    }

    static func color(_ signal: Signal, state: AgentState? = nil) -> Color {
        Color(nsColor: nsColor(signal, state: state))
    }

    /// Menus and the menu bar icon: the same colors as the bar, except grey
    /// uses the system label color so it shows on a light menu too.
    static func menuBarColor(_ signal: Signal, state: AgentState? = nil) -> NSColor {
        signal == .resting ? NSColor.labelColor.withAlphaComponent(0.35) : nsColor(signal)
    }

    static func label(for agent: Agent, signal: Signal) -> String {
        label(state: agent.state, kind: agent.kind, progress: agent.progress, signal: signal)
    }

    static func label(for task: BackgroundAgent) -> String {
        label(state: task.state, kind: task.kind, progress: task.progress, signal: task.signal)
    }

    static func label(state: AgentState, kind: BlockedKind?, progress: Int?, signal: Signal) -> String {
        switch state {
        case .blocked:
            switch kind {
            case .permission?: return L("Needs approval", "等你确认")
            case .question?: return L("Has a question", "等你回答")
            case .auth?: return L("Needs login", "等你登录")
            case nil: return L("Needs you", "等你处理")
            }
        case .working:
            if let progress { return L("Working \(progress)%", "工作中 \(progress)%") }
            return L("Working", "工作中")
        case .done: return signal == .finished ? L("Just finished", "刚完成") : L("Done", "已完成")
        case .error: return signal == .failed ? L("Failed", "出错了") : L("Had an error", "出过错")
        case .idle: return L("Idle", "空闲")
        }
    }

    static func appName(_ app: String?) -> String? {
        switch app {
        case "claude-code"?: return "Claude Code"
        case "codex"?: return "Codex"
        case "antigravity"?: return "Antigravity"
        case let other?: return other
        case nil: return nil
        }
    }
}
