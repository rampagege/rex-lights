import AppKit
import Carbon.HIToolbox
import RexLightsCore
import SwiftUI

// MARK: - Controller

/// Every agent's live screen on one screen, one column per session. Opens
/// with ⌥` or from the menu; Esc, a click outside the cards, or ⌥` again
/// closes it. It takes the keyboard without activating Rex Lights, so the app
/// you were in stays in front.
@MainActor
final class OverviewController {
    private let monitor: AgentMonitor
    private let settings: AppSettings
    private let feed: ScreenFeed
    private var panel: OverviewPanel?
    private let hotKey = GlobalHotKey(id: 1)
    private var registered: OverviewShortcut?
    private let selection = OverviewSelection()
    private var order: [String] = []
    private var keyMonitor: Any?

    init(monitor: AgentMonitor, settings: AppSettings, feed: ScreenFeed) {
        self.monitor = monitor
        self.settings = settings
        self.feed = feed
        hotKey.action = { [weak self] in self?.toggle() }
        applyHotKey()
    }

    /// Registers the shortcut picked in Settings; says so in Settings when
    /// another app already has it.
    func applyHotKey() {
        let wanted = settings.overviewShortcut
        guard wanted != registered else { return }
        hotKey.unregister()
        registered = wanted
        guard let key = wanted.key else {
            settings.shortcutProblem = nil
            return
        }
        let status = hotKey.register(keyCode: key.code, modifiers: key.modifiers)
        settings.shortcutProblem = status == noErr ? nil : L(
            "\(wanted.label) is taken by another app (error \(status)). Pick another one.",
            "\(wanted.label) 被别的 app 占用了（错误 \(status)），换一个吧。"
        )
    }

    var isShown: Bool { panel?.isVisible ?? false }

    func toggle() {
        isShown ? close() : show()
    }

    /// Opens on the given screen, or the one with the pointer.
    func show(on chosen: NSScreen? = nil) {
        guard !isShown else { return }
        let mouse = NSEvent.mouseLocation
        let screen = chosen ?? NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let frame = screen?.frame else { return }

        let panel = OverviewPanel(frame: frame)
        panel.onCancel = { [weak self] in self?.close() }
        // Switching to another app (⌘Tab, a click elsewhere) puts it away.
        panel.onResignKey = { [weak self] in self?.close() }
        order = OverviewView.urgencyOrder(monitor)
        // The most urgent card is picked to start with.
        selection.agentID = OverviewView.ordered(monitor, order: order).first?.agents.first?.id
        let view = OverviewView(
            monitor: monitor, feed: feed, size: frame.size,
            order: order,
            onJump: { [weak self] agent in
                self?.close()
                self?.monitor.jump(to: agent)
            },
            onClose: { [weak self] in self?.close() },
            selection: selection
        )
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = self.panel, panel.isKeyWindow,
                  !(panel.firstResponder is NSText)       // typing a reply keeps its keys
            else { return event }
            return self.handleKey(event) ? nil : event
        }
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: frame.size)
        panel.contentView = host
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1
        }
        self.panel = panel
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                panel.orderOut(nil)
                // Dropping the view ends its screen watching.
                panel.contentView = nil
            }
        })
    }
}

// MARK: - Keyboard

extension OverviewController {
    private var selectedAgent: Agent? {
        selection.agentID.flatMap { id in monitor.agents.first { $0.id == id } }
    }

    /// Arrows pick a card, Return jumps to it, 1–9 pick that option of its
    /// prompt (checked like the buttons: the prompt must still be the same).
    fileprivate func handleKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        let direction: OverviewNavigation.Direction? = switch Int(event.keyCode) {
        case kVK_UpArrow: .up
        case kVK_DownArrow: .down
        case kVK_LeftArrow: .left
        case kVK_RightArrow: .right
        default: nil
        }
        if let direction {
            let columns = OverviewView.ordered(monitor, order: order).map { $0.agents.map(\.id) }
            selection.agentID = OverviewNavigation.move(direction, from: selection.agentID, in: columns)
            return true
        }
        if event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_ANSI_KeypadEnter) {
            guard let agent = selectedAgent else { return true }
            close()
            monitor.jump(to: agent)
            return true
        }
        if let digit = event.charactersIgnoringModifiers.flatMap(Int.init), (1...9).contains(digit) {
            answer(digit - 1)
            return true
        }
        return false
    }

    private func answer(_ index: Int) {
        guard settings.allowAnswers, let agent = selectedAgent, agent.state == .blocked,
              let screen = feed.screens[agent.blockID], let prompt = ChoicePrompt.detect(in: screen.texts),
              prompt.options.indices.contains(index)
        else {
            NSSound.beep()
            return
        }
        Task {
            if await feed.choose(index, of: prompt, agent: agent) != .sent { NSSound.beep() }
        }
    }
}

/// The card the arrow keys picked in the overview.
@MainActor
@Observable
final class OverviewSelection {
    var agentID: String?
}

/// A borderless full-screen panel that takes the keyboard without making
/// Rex Lights the active app.
final class OverviewPanel: NSPanel {
    var onCancel: (() -> Void)?
    var onResignKey: (() -> Void)?

    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) { onCancel?() } else { super.keyDown(with: event) }
    }
}

// MARK: - View

struct OverviewView: View {
    let monitor: AgentMonitor
    let feed: ScreenFeed
    let size: CGSize
    /// Session IDs in the order they had when the overview opened. The order
    /// stays put while it's open (answering one agent mustn't slide another
    /// under the pointer); sessions that appear later go at the end.
    let order: [String]
    let onJump: (Agent) -> Void
    let onClose: () -> Void
    var selection = OverviewSelection()

    /// Bumped whenever cards may have moved, which disarms answer buttons
    /// for a moment.
    @State private var layoutVersion = 0

    private static let gap: CGFloat = 28
    private static let hPad: CGFloat = 56

    typealias Session = (id: String, label: String, agents: [Agent])

    @MainActor
    static func grouped(_ monitor: AgentMonitor) -> [Session] {
        var result: [Session] = []
        for agent in monitor.agents {
            if let last = result.last, last.id == agent.sessionID {
                result[result.count - 1].agents.append(agent)
            } else {
                result.append((agent.sessionID, agent.sessionName, [agent]))
            }
        }
        return result
    }

    /// Sessions in the bar's order, except that sessions with an agent
    /// waiting on you (then failed ones) come first: they're why you opened it.
    @MainActor
    static func urgencyOrder(_ monitor: AgentMonitor) -> [String] {
        func rank(_ session: Session) -> Int {
            let best = session.agents.map(monitor.signal(for:)).min() ?? .resting
            return best <= .failed ? best.rawValue : Signal.failed.rawValue + 1
        }
        return grouped(monitor).enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element.id)
    }

    private var sessions: [Session] { Self.ordered(monitor, order: order) }

    /// The sessions in `order`, ones that came later at the end.
    @MainActor
    static func ordered(_ monitor: AgentMonitor, order: [String]) -> [Session] {
        let all = grouped(monitor)
        let position = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return all.enumerated()
            .sorted { (position[$0.element.id] ?? order.count + $0.offset, $0.offset) < (position[$1.element.id] ?? order.count + $1.offset, $1.offset) }
            .map(\.element)
    }

    /// What decides where cards sit: which agents, and which show answers.
    private var layoutKey: String {
        sessions.flatMap(\.agents).map { agent in
            let options = agent.state == .blocked
                ? (feed.screens[agent.blockID].flatMap { ChoicePrompt.detect(in: $0.texts) }?.options.count ?? -1)
                : 0
            return "\(agent.id):\(options)"
        }.joined(separator: ",")
    }

    private var targets: Set<ScreenTarget> { Set(monitor.agents.map(\.screenTarget)) }

    /// Columns and card size for sessions with these agent counts: as many
    /// columns as fit (one per session), cards as big as the screen allows,
    /// so that a column of up to three cards fits its height, between 300
    /// and 720 pt wide.
    static func layout(sessions counts: [Int], in size: CGSize) -> (columns: Int, cardWidth: CGFloat, contentWidth: CGFloat) {
        let available = size.width - hPad * 2
        let columns = max(1, min(counts.count, Int((available + gap) / (300 + gap))))
        let widthFit = (available - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let tallest = CGFloat(min(max(counts.max() ?? 1, 1), 3))
        let usable = size.height - 200 - 14 * (tallest - 1)       // header, column titles, spacing
        let heightFit = (usable / tallest - 64) / 0.56             // minus a card's footer
        let cardWidth = max(300, min(720, widthFit, heightFit)).rounded(.down)
        let contentWidth = min(available, cardWidth * CGFloat(columns) + gap * CGFloat(columns - 1))
        return (columns, cardWidth, contentWidth)
    }

    var body: some View {
        let sessions = self.sessions
        let layout = Self.layout(sessions: sessions.map(\.agents.count), in: size)
        let cardWidth = layout.cardWidth
        let rows = stride(from: 0, to: sessions.count, by: layout.columns)
            .map { Array(sessions[$0..<min($0 + layout.columns, sessions.count)]) }

        ZStack(alignment: .top) {
            Color.black.opacity(0.72)
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)
                .accessibilityLabel(L("Close", "关闭"))

            VStack(alignment: .leading, spacing: 26) {
                header
                if sessions.isEmpty {
                    Text(L("No agent has reported a status yet.", "还没有 agent 上报状态。"))
                        .font(.title3)
                        .foregroundStyle(.secondary)
                } else {
                    GeometryReader { viewport in
                        ScrollViewReader { scroller in
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 36) {
                                ForEach(rows.indices, id: \.self) { r in
                                    HStack(alignment: .top, spacing: Self.gap) {
                                        ForEach(rows[r], id: \.id) { session in
                                            column(session, width: cardWidth)
                                        }
                                    }
                                }
                            }
                            .padding(.bottom, 40)
                            // The scroll view keeps clicks from the backdrop behind it, so
                            // the empty space between and below the cards closes too.
                            .frame(minWidth: viewport.size.width, minHeight: viewport.size.height, alignment: .topLeading)
                            .background { Color.clear.contentShape(Rectangle()).onTapGesture(perform: onClose) }
                        }
                        .onChange(of: selection.agentID) { _, id in
                            guard let id else { return }
                            withAnimation(.easeOut(duration: 0.15)) { scroller.scrollTo(id) }
                        }
                        }
                    }
                }
            }
            // As wide as the cards, in the middle of the screen.
            .frame(width: layout.contentWidth, alignment: .leading)
            .padding(.top, 52)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .environment(\.colorScheme, .dark)
        .watchingScreens(feed, targets)
        .onChange(of: layoutKey) { layoutVersion += 1 }
        .onExitCommand(perform: onClose)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Text(L("All agents", "全部 agent"))
                .font(.system(size: 24, weight: .semibold))
            ForEach([Signal.needsYou, .failed, .working, .finished], id: \.self) { signal in
                let n = monitor.count(signal)
                if n > 0 {
                    Text("\(Self.word(signal)) \(n)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.color(signal))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.color(signal).opacity(0.16)))
                }
            }
            Spacer()
            HStack(spacing: 14) {
                let shortcut = monitor.settings.overviewShortcut
                Text(shortcut == .off
                     ? L("Esc closes", "Esc 关闭")
                     : L("\(shortcut.label) or Esc closes", "\(shortcut.label) 或 Esc 关闭"))
                Text(L("Arrows pick · Return jumps · 1–9 answer", "方向键选 · 回车跳过去 · 1–9 回答"))
            }
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
        }
    }

    private static func word(_ signal: Signal) -> String {
        switch signal {
        case .needsYou: return L("Needs you", "等你")
        case .failed: return L("Failed", "出错")
        case .working: return L("Working", "工作中")
        case .finished: return L("Finished", "刚完成")
        case .resting: return L("Idle", "空闲")
        }
    }

    private func column(_ session: (id: String, label: String, agents: [Agent]), width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(session.label.uppercased())
                    .font(.system(size: 13, weight: .semibold))
                    .tracking(1)
                    .foregroundStyle(Color.primary.opacity(0.85))
                Text(L(session.agents.count == 1 ? "1 agent" : "\(session.agents.count) agents", "\(session.agents.count) 个 agent"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            ForEach(session.agents) { agent in
                OverviewCard(
                    agent: agent,
                    signal: monitor.signal(for: agent),
                    screen: feed.screens[agent.blockID],
                    width: width,
                    now: monitor.now,
                    feed: feed,
                    allowAnswers: monitor.settings.allowAnswers,
                    layoutVersion: layoutVersion,
                    selected: selection.agentID == agent.id,
                    onJump: { onJump(agent) }
                )
                .id(agent.id)
            }
        }
        .frame(width: width, alignment: .topLeading)
    }
}

/// One agent in the overview: its screen, its name, and for a waiting agent
/// the answers.
struct OverviewCard: View {
    let agent: Agent
    let signal: Signal
    let screen: TerminalScreen?
    let width: CGFloat
    let now: Date
    let feed: ScreenFeed
    let allowAnswers: Bool
    let layoutVersion: Int
    var selected = false
    let onJump: () -> Void

    @State private var hovering = false

    private var border: Color {
        if selected { return .white }
        switch signal {
        case .needsYou, .failed: return Palette.color(signal)
        default: return Color.white.opacity(hovering ? 0.35 : 0.12)
        }
    }

    /// Big enough to read; the screen is rewrapped to the card, so a wide
    /// terminal shows its latest lines instead of shrinking to fit.
    static let fontSize: CGFloat = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onJump) {
                VStack(alignment: .leading, spacing: 0) {
                    TerminalView(screen: screen, fontSize: Self.fontSize, reflow: true)
                        .frame(width: width, height: (width * 0.56).rounded())
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            StatusDot(signal: signal, state: agent.state)
                            Text(agent.title)
                                .font(.system(size: 14, weight: .semibold))
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 6)
                            Text(Palette.label(for: agent, signal: signal))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(signal == .resting ? Color.secondary : Palette.color(signal))
                        }
                        Text(AgentText.subtitle(agent, now: now, session: false))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.leading, 17)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("Click to jump to this agent", "点击跳到这个 agent"))
            .accessibilityLabel(L("Jump to \(agent.title)", "跳到 \(agent.title)"))

            if allowAnswers, agent.state == .blocked {
                AgentAnswerArea(agent: agent, screen: screen, feed: feed, compact: true, activatesApp: false, layoutVersion: layoutVersion)
                    .id(agent.id)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
            }
        }
        .frame(width: width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.115)))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(border, lineWidth: 2))
        .shadow(color: signal == .needsYou ? Palette.color(.needsYou).opacity(0.25) : .black.opacity(0.35), radius: signal == .needsYou ? 10 : 14)
        .onHover { hovering = $0 }
    }
}

// MARK: - Global hot key

/// A system-wide keyboard shortcut (Carbon hot keys need no Accessibility
/// permission).
@MainActor
final class GlobalHotKey {
    var action: (() -> Void)?
    private let id: UInt32
    private var ref: EventHotKeyRef?

    private static var handlers: [UInt32: GlobalHotKey] = [:]
    private static var installed = false

    init(id: UInt32) {
        self.id = id
    }

    /// - Returns: `noErr`, or why it couldn't be registered.
    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32) -> OSStatus {
        unregister()
        Self.installHandler()
        let hotKeyID = EventHotKeyID(signature: OSType(0x5278_4C74), id: id)   // 'RxLt'
        var newRef: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &newRef)
        guard status == noErr, let newRef else { return status == noErr ? OSStatus(eventInternalErr) : status }
        ref = newRef
        Self.handlers[id] = self
        return noErr
    }

    func unregister() {
        guard let ref else { return }
        UnregisterEventHotKey(ref)
        self.ref = nil
        Self.handlers[id] = nil
    }

    fileprivate static func fire(_ id: UInt32) {
        handlers[id]?.action?()
    }

    private static func installHandler() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotKeyPressed, 1, &spec, nil, nil)
    }
}

private func hotKeyPressed(_: EventHandlerCallRef?, _ event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
    )
    guard status == noErr else { return status }
    let id = hotKeyID.id
    DispatchQueue.main.async {
        MainActor.assumeIsolated { GlobalHotKey.fire(id) }
    }
    return noErr
}
