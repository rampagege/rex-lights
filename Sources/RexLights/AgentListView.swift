import RexLightsCore
import SwiftUI

/// The detail list shown when hovering over the bar.
struct AgentListView: View {
    let monitor: AgentMonitor
    let onSelect: (Agent) -> Void

    private var groups: [(session: String, label: String, agents: [Agent])] {
        var result: [(String, String, [Agent])] = []
        for agent in monitor.agents {
            if let last = result.last, last.0 == agent.sessionID {
                result[result.count - 1].2.append(agent)
            } else {
                result.append((agent.sessionID, agent.sessionName, [agent]))
            }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().opacity(0.5)
            content
            if monitor.needsRemoteControl {
                Divider().opacity(0.5)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("To jump to other sessions, turn on Remote Control in Rex Settings → General.",
                           "要跳到其他会话，请在 Rex 设置 → General 中打开 Remote Control。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(L("Open Rex Settings", "打开 Rex 设置")) { AgentMonitor.openRexSettings() }
                        .buttonStyle(.link)
                        .font(.caption)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
        .frame(width: 340)
        // Rebuild every row when the language changes in Settings.
        .id(monitor.settings.language)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Rex Agents").font(.headline)
            Spacer()
            ForEach([Signal.needsYou, .failed, .working, .finished], id: \.self) { signal in
                let n = monitor.count(signal)
                if n > 0 {
                    HStack(spacing: 3) {
                        Circle().fill(Palette.color(signal)).frame(width: 7, height: 7)
                        Text("\(n)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    @ViewBuilder
    private var content: some View {
        switch monitor.connection {
        case .missingCLI:
            message(L("rex command not found. Install Rex, or run in Terminal:", "找不到 rex 命令。请安装 Rex，或在终端执行：")
                + "\ndefaults write dev.rexlights.RexLights rexPath /path/to/rex")
        case let .offline(reason):
            message(L("Can't reach the Rex server: \(reason)", "连不上 Rex server：\(reason)"))
        case .starting where monitor.agents.isEmpty:
            message(L("Connecting to Rex…", "正在连接 Rex…"))
        default:
            if monitor.agents.isEmpty {
                message(L(
                    "No agent has reported a status yet.\nClaude Code, Codex and other programs that speak OSC 7501 show up here once they run.",
                    "还没有 agent 上报状态。\nClaude Code、Codex 等支持 OSC 7501 的程序运行后会出现在这里。"
                ))
            } else if monitor.agents.count > 7 {
                ScrollView { list }.frame(height: 420)
            } else {
                list
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(groups, id: \.session) { group in
                Text(group.label.uppercased())
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .padding(.bottom, 2)
                ForEach(group.agents) { agent in
                    AgentRow(agent: agent, signal: monitor.signal(for: agent), now: monitor.now) {
                        onSelect(agent)
                    }
                }
            }
        }
        .padding(.bottom, 6)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(12)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct AgentRow: View {
    let agent: Agent
    let signal: Signal
    let now: Date
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 9) {
                Circle()
                    .fill(Palette.color(signal, state: agent.state))
                    .frame(width: 9, height: 9)
                    .shadow(color: signal == .resting ? .clear : Palette.color(signal), radius: 4)
                    .padding(.top, 4)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(agent.title)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 4)
                        Text(Palette.label(for: agent, signal: signal))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(signal == .resting ? Color.secondary : Palette.color(signal))
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let msg = agent.msg {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(2)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hovering ? Color.primary.opacity(0.08) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .onHover { hovering = $0 }
        .help(L("Click to jump to this agent", "点击跳到这个 agent"))
    }

    private var subtitle: String {
        var parts: [String] = []
        if let app = Palette.appName(agent.app) { parts.append(app) }
        if let index = agent.windowIndex { parts.append("Tab \(index)") }
        if let updated = agent.updatedAt {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .short
            formatter.locale = Locale(identifier: Lang.isChinese ? "zh-Hans" : "en")
            parts.append(formatter.localizedString(for: updated, relativeTo: max(now, updated)))
        }
        return parts.joined(separator: " · ")
    }
}
