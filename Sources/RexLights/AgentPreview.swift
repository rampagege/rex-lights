import AppKit
import RexLightsCore
import SwiftUI

// MARK: - Watching

extension View {
    /// Keeps these terminals' screens fresh in `feed` while the view is shown.
    func watchingScreens(_ feed: ScreenFeed, _ targets: Set<ScreenTarget>) -> some View {
        task(id: targets) {
            guard !targets.isEmpty else { return }
            let token = feed.watch(targets)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
            }
            feed.unwatch(token)
        }
    }
}

extension Agent {
    var screenTarget: ScreenTarget { ScreenTarget(sessionID: sessionID, blockID: blockID, host: host) }
}

enum AgentText {
    /// A waiting agent can request a review without showing a choice prompt.
    static func waitingReason(_ agent: Agent) -> String? {
        guard agent.state == .blocked, let message = agent.msg?.trimmingCharacters(in: .whitespacesAndNewlines),
              !message.isEmpty, message != agent.title else { return nil }
        if agent.kind == .permission, message == "Approve plan" {
            return L("Approve plan", "请审阅计划（Approve plan）")
        }
        return message
    }

    /// "billing · Tab 1 · Claude Code · 2 min ago"
    /// - Parameter tab: name the tab when there's no project to name
    ///   (the overview shows the tab elsewhere).
    static func subtitle(_ agent: Agent, now: Date, session: Bool, tab: Bool = true) -> String {
        var parts: [String] = []
        if session { parts.append(agent.sessionName) }
        // The project says more than the tab, unless the session is named after it.
        if let project = agent.projectBesidesSession {
            parts.append(project)
        } else if tab, let index = agent.windowIndex {
            parts.append("Tab \(index)")
        }
        if let app = Palette.appName(agent.app) { parts.append(app) }
        if let updated = agent.updatedAt {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .short
            formatter.locale = Locale(identifier: Lang.isChinese ? "zh-Hans" : "en")
            parts.append(formatter.localizedString(for: updated, relativeTo: max(now, updated)))
        }
        return parts.joined(separator: " · ")
    }

    static func replyPlaceholder(_ agent: Agent) -> String {
        let app = Palette.appName(agent.app) ?? L("the agent", "agent")
        return L("Reply to \(app)…  Return sends", "回复 \(app)…  回车发送")
    }
}

// MARK: - Answering

extension Agent {
    /// An answer area's identity: the pane and the record it answers. The
    /// light keeps its pane's id when another record leads it, but a draft
    /// typed for one record mustn't go to another.
    var answerIdentity: [String] { [id, recordID] }
}

/// Keep keyboard feedback on the open surface even if the answered card
/// leaves the current filter.
@MainActor
@Observable
final class AnswerFeedback {
    private(set) var note: (text: String, color: Color)?
    @ObservationIgnored private var noteTask: Task<Void, Never>?
    @ObservationIgnored private(set) var sending = false

    func answer(_ index: Int, agent: Agent, prompt: ChoicePrompt, owner: Int?, feed: ScreenFeed) {
        guard !sending else {
            flash(L("Still sending the previous answer. Try again shortly.", "上一个回答仍在发送，请稍后再试。"))
            return
        }
        sending = true
        noteTask?.cancel()
        let prefix = "\(agent.title) · \(index + 1) · "
        note = (prefix + L("Sending…", "发送中…"), .primary)
        Task {
            let result = await feed.choose(index, of: prompt, agent: agent, owner: owner)
            sending = false
            show(result, prefix: prefix)
        }
    }

    func show(_ result: ScreenFeed.SendResult, prefix: String = "") {
        let message: (String, Color)
        switch result {
        case .sent:
            message = (L("Sent", "已发送"), Palette.color(.finished))
        case .changed:
            message = (L("The screen changed, so nothing was sent. Look again.", "画面变了，没有发送。再看一眼。"), Palette.color(.needsYou))
        case .agentNotInFront:
            message = (L("The agent isn't in front in this terminal any more; nothing was sent.", "这个终端前台已经不是 agent，没有发送。"), Palette.color(.needsYou))
        case .typedOnly:
            message = (L("Typed, but Enter wasn't pressed: the screen didn't show the text in the agent's input. Jump over to check.",
                      "字已经打进去了，但没按回车：画面上没看到它进了 agent 的输入框。跳过去看一下。"), Palette.color(.needsYou))
        case .needsText:
            message = (L("Type your answer in the terminal.", "请在终端里输入你的答案。"), Palette.color(.needsYou))
        case let .failed(reason):
            message = (L("Couldn't send: \(reason)", "发送失败：\(reason)"), Palette.color(.failed))
        }
        flash(prefix + message.0, message.1)
    }

    /// Shows `text` for a few seconds.
    func flash(_ text: String, _ color: Color = .secondary) {
        note = (text, color)
        noteTask?.cancel()
        noteTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.note = nil }
        }
    }
}

struct KeyboardNotice: View {
    let feedback: AnswerFeedback

    var body: some View {
        if let note = feedback.note {
            Text(note.text)
                .font(.callout.weight(.medium))
                .foregroundStyle(note.color)
                .lineLimit(3)
                .truncationMode(.middle)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .padding(12)
                .allowsHitTesting(false)
        }
    }
}

/// The options of a prompt the agent is waiting on, or a reply field.
/// Everything typed goes through `ScreenFeed`, which checks the screen first.
struct AgentAnswerArea: View {
    let agent: Agent
    let screen: TerminalScreen?
    let feed: ScreenFeed
    /// Small cards: options side by side, shortened.
    var compact = false
    /// The question above the options; by default only when not compact.
    var showsQuestion: Bool?
    /// A popover only takes typing once Rex Lights is the active app. The
    /// overview panel takes it without that, leaving your app in front.
    var activatesApp = true
    /// Changes whenever the layout around the buttons may have moved (the
    /// overview's cards shifting); buttons wait a moment before taking clicks.
    var layoutVersion = 0
    var onJump: (() -> Void)?

    @State private var reply = ""
    @State private var busy = false
    /// False for a moment after the buttons appear or the prompt changes,
    /// so a click aimed at what was there before doesn't land on them.
    @State private var armed = false
    @State private var feedback = AnswerFeedback()
    @FocusState private var replyFocused: Bool
    /// The process a draft is written for: the one in front when typing
    /// began. Another agent can take the pane over under the same record.
    @State private var draftOwner: Int?

    /// The process the person sees answering for this record.
    private var owner: Int? { screen?.owners[agent.recordID] }

    /// Only a waiting agent gets option buttons: an agent that isn't
    /// waiting has nothing on screen that should be answered.
    private var prompt: ChoicePrompt? {
        guard agent.state == .blocked, let screen else { return nil }
        return ChoicePrompt.detect(in: screen.texts)
    }

    var body: some View {
        let prompt = self.prompt
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            if let screen, !screen.inFront(record: agent.recordID) {
                hint(L("The agent isn't the program in front in this terminal, so nothing can be sent from here.",
                       "这个终端前台不是 agent 了，不能从这里发送。"))
            } else if let prompt {
                if showsQuestion ?? !compact, let question = prompt.question {
                    Text(prompt.step.map { "\($0)  \(question)" } ?? question)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(compact ? 4 : 8)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(Text(verbatim: question))
                }
                options(prompt)
                    .disabled(!armed)
                    .opacity(armed ? 1 : 0.6)
            } else if agent.asksWhileWorking {
                // Never the reply field: it would send a new message.
                if let screen, let count = QueuedQuestions.count(in: screen.texts) {
                    openButton(count)
                        .disabled(!armed)
                        .opacity(armed ? 1 : 0.6)
                } else if screen != nil {
                    hint(L("Answer this one in the terminal.", "这个要到终端里回答。"))
                }
            } else if agent.state == .working {
                // A prompt can pop up while it works; typing into one would
                // pick an option. Wait until it stops.
                hint(L("Working. You can reply once it stops.", "工作中，停下来后可以回复。"))
            } else if screen != nil {
                replyField
            }
            if let note = feedback.note {
                Text(note.text)
                    .font(.caption)
                    .foregroundStyle(note.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(busy)
        .onChange(of: reply) { _, text in
            if text.isEmpty { draftOwner = nil } else if draftOwner == nil { draftOwner = owner }
        }
        .onChange(of: owner) { _, now in
            // A new process in front: the draft was meant for the one before.
            guard let draftOwner, let now, now != draftOwner else { return }
            reply = ""
            feedback.flash(L("Another agent took over this terminal, so your draft was cleared.",
                    "这个终端换了一个 agent，草稿已清空。"), Palette.color(.needsYou))
        }
        .task(id: "\(prompt?.identity ?? "")#\(layoutVersion)") {
            armed = false
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { armed = true }
        }
    }

    private func hint(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let onJump, !compact {
                Button(L("Jump to it", "跳过去"), action: onJump)
            }
        }
    }

    // MARK: Questions asked while working

    /// Opens the questions in the terminal, on a click only: it changes what
    /// the terminal shows. They then appear as options here.
    private func openButton(_ count: Int) -> some View {
        HStack {
            Button(count == 1 ? L("Answer the question", "回答问题") : L("Answer \(count) questions", "回答 \(count) 个问题")) {
                guard armed, !busy else { return }
                busy = true
                Task {
                    let result = await feed.openQuestions(agent: agent, owner: owner)
                    busy = false
                    if result != .sent { feedback.show(result) }
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.color(.needsYou))
            .foregroundStyle(Color.black.opacity(0.85))
            Spacer(minLength: 8)
            if let onJump, !compact {
                Button(L("Jump to it", "跳过去"), action: onJump)
            }
        }
    }

    // MARK: Options

    private func options(_ prompt: ChoicePrompt) -> some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 4) {
            ForEach(Array(prompt.options.enumerated()), id: \.offset) { index, option in
                optionButton(prompt, index, option)
            }
            if let onJump, !compact {
                HStack {
                    Spacer()
                    Button(L("Jump to it", "跳过去"), action: onJump)
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
            }
        }
    }

    private func optionButton(_ prompt: ChoicePrompt, _ index: Int, _ option: ChoicePrompt.Option) -> some View {
        let current = index == prompt.selected
        let amber = Palette.color(.needsYou)
        return Button {
            choose(index, of: prompt)
        } label: {
            HStack(spacing: 8) {
                Text("\(option.number)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .frame(width: 18, height: 18)
                    .background(RoundedRectangle(cornerRadius: 4).fill(current ? Color.black.opacity(0.18) : Color.primary.opacity(0.10)))
                Text(option.label)
                    .font(.system(size: compact ? 12 : 13, weight: current ? .semibold : .regular))
                    .lineLimit(compact ? 1 : 2)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, compact ? 4 : 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(current ? Color.black.opacity(0.85) : Color.primary)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(current ? amber : Color.primary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.primary.opacity(current ? 0 : 0.10))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(option.label)
        .accessibilityLabel(L("Option \(option.number): \(option.label)", "选项 \(option.number)：\(option.label)"))
    }

    private func choose(_ index: Int, of prompt: ChoicePrompt) {
        guard armed, !busy else { return }
        busy = true
        Task {
            let result = await feed.choose(index, of: prompt, agent: agent, owner: owner)
            busy = false
            feedback.show(result)
            if result == .needsText { onJump?() }
        }
    }

    // MARK: Reply

    private var replyField: some View {
        HStack(spacing: 8) {
            TextField(AgentText.replyPlaceholder(agent), text: $reply)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.black.opacity(0.25)))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.primary.opacity(replyFocused ? 0.35 : 0.16))
                )
                .focused($replyFocused)
                .onSubmit(send)
                .simultaneousGesture(TapGesture().onEnded {
                    if activatesApp { NSApp.activate() }
                    replyFocused = true
                })
                .accessibilityLabel(L("Reply to this agent", "回复这个 agent"))
            if let onJump, !compact {
                Button(L("Jump to it", "跳过去"), action: onJump)
                    .controlSize(.regular)
            }
        }
    }

    private func send() {
        let text = reply
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        busy = true
        Task {
            let result = await feed.reply(text, agent: agent, owner: draftOwner ?? owner)
            busy = false
            if result == .sent { reply = "" }
            feedback.show(result)
        }
    }

}

// MARK: - Preview card (hovering a light)

/// One agent's live screen, with a way to answer it. Shown when the pointer
/// rests on a light.
struct AgentPreviewCard: View {
    let monitor: AgentMonitor
    let feed: ScreenFeed
    let agentID: String
    var screenSize = CGSize(width: 1440, height: 900)
    let onJump: (Agent) -> Void

    /// 900×520 at 100%, scaled in Settings, never more than most of the
    /// screen (the header and answers need room too).
    private var width: CGFloat {
        min(900 * monitor.settings.previewScale, screenSize.width * 0.9).rounded()
    }

    private var screenHeight: CGFloat {
        min(520 * monitor.settings.previewScale, screenSize.height * 0.62).rounded()
    }

    var body: some View {
        if let agent = monitor.agents.first(where: { $0.id == agentID }) {
            card(agent)
                .watchingScreens(feed, [agent.screenTarget])
        } else {
            Text(L("This agent is gone.", "这个 agent 已经不在了。"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(16)
                .frame(width: width)
        }
    }

    private func card(_ agent: Agent) -> some View {
        let signal = monitor.signal(for: agent)
        let screen = feed.screens[agent.paneKey]
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    StatusDot(signal: signal, state: agent.state)
                    Text(agent.title)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 6)
                    StatusChip(agent: agent, signal: signal)
                }
                Text(AgentText.subtitle(agent, now: monitor.now, session: true))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.leading, 17)
                if let reason = AgentText.waitingReason(agent) {
                    Text(verbatim: reason)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Palette.color(.needsYou))
                        .lineLimit(1)
                        .padding(.leading, 17)
                        .help(Text(verbatim: reason))
                }
                BackgroundAgentList(agents: agent.background)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)

            TerminalView(screen: screen, fontSize: 10.5)
                .frame(width: width, height: screenHeight)
                .contentShape(Rectangle())
                .onTapGesture { onJump(agent) }
                .help(L("Click to jump to this agent", "点击跳到这个 agent"))

            Group {
                if monitor.settings.allowAnswers {
                    // A fresh one per agent: no draft or "Sent" carried over,
                    // also when another record of the pane takes the lead.
                    AgentAnswerArea(agent: agent, screen: screen, feed: feed) { onJump(agent) }
                        .id(agent.answerIdentity)
                } else {
                    HStack {
                        LiveBadge()
                        Spacer()
                        Button(L("Jump to it", "跳过去")) { onJump(agent) }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(width: width)
    }
}

/// "Background: code-review Sources · Working", one line for each agent
/// running in the background of the pane, unless it's resting.
struct BackgroundAgentList: View {
    let agents: [BackgroundAgent]
    var limit = 3

    var body: some View {
        let shown = agents.filter { $0.signal != .resting }
        ForEach(Array(shown.prefix(limit).enumerated()), id: \.offset) { _, agent in
            HStack(spacing: 5) {
                StatusDot(signal: agent.signal, state: agent.state, size: 6)
                HStack(spacing: 3) {
                    Text(L("Background: \(agent.title)", "后台：\(agent.title)"))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(-1)
                    Text("· " + Palette.label(for: agent))
                        .foregroundStyle(agent.signal == .working ? Color.secondary : Palette.color(agent.signal))
                        .lineLimit(1)
                }
            }
            .font(.caption)
            .padding(.leading, 6)
        }
        if shown.count > limit {
            Text(L("and \(shown.count - limit) more in the background", "后台还有 \(shown.count - limit) 个"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.leading, 17)
        }
    }
}

struct StatusDot: View {
    let signal: Signal
    let state: AgentState
    var size: CGFloat = 9

    var body: some View {
        Circle()
            .fill(Palette.color(signal, state: state))
            .frame(width: size, height: size)
            .shadow(color: signal == .resting ? .clear : Palette.color(signal), radius: 4)
    }
}

struct StatusChip: View {
    let agent: Agent
    let signal: Signal

    var body: some View {
        let color = signal == .resting ? Color.secondary : Palette.color(signal)
        Text(Palette.label(for: agent, signal: signal))
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(signal == .resting ? Color.primary.opacity(0.08) : Palette.color(signal).opacity(0.15)))
    }
}

struct LiveBadge: View {
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(Palette.color(.finished)).frame(width: 6, height: 6)
            Text(L("Live · refreshes every second", "实时画面 · 每秒刷新"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
