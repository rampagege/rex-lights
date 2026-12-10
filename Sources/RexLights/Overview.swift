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
    /// another app already has it. One that failed is tried again on the
    /// next settings change: the other app may have let go of it.
    func applyHotKey() {
        let wanted = settings.overviewShortcut
        guard wanted != registered else { return }
        hotKey.unregister()
        registered = nil
        guard let key = wanted.key else {
            registered = wanted
            settings.shortcutProblem = nil
            return
        }
        let status = hotKey.register(keyCode: key.code, modifiers: key.modifiers)
        if status == noErr { registered = wanted }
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
        selection.filter = settings.overviewFilter
        // The most urgent visible card is picked to start with.
        selection.agentID = OverviewView.shown(monitor, order: order, filter: selection.filter).first?.id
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
        // Frosted glass, so the apps and desktop behind don't show through.
        let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.appearance = NSAppearance(named: .darkAqua)
        host.frame = glass.bounds
        host.autoresizingMask = [.width, .height]
        glass.addSubview(host)
        panel.contentView = glass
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
    /// The picked card, if the filter shows it: keys act only on what's on
    /// screen.
    private var selectedAgent: Agent? {
        let shown = OverviewView.shown(monitor, order: order, filter: selection.filter)
        return selection.agentID.flatMap { id in shown.first { $0.id == id } }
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
            let size = panel?.frame.size ?? CGSize(width: 1440, height: 900)
            let columns = OverviewView.navigationColumns(monitor: monitor, order: order, filter: selection.filter, size: size)
            selection.agentID = OverviewNavigation.move(direction, from: selection.agentID, in: columns)
            return true
        }
        if event.keyCode == UInt16(kVK_Tab) {
            let choices = OverviewFilter.choices(counts: OverviewView.counts(monitor), active: selection.filter)
            selection.filter = OverviewFilter.step(from: selection.filter, in: choices, backwards: event.modifierFlags.contains(.shift))
            settings.overviewFilter = selection.filter
            OverviewView.keepSelectionShown(selection, monitor: monitor, order: order)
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
            if await feed.choose(index, of: prompt, agent: agent, owner: screen.owners[agent.recordID]) != .sent { NSSound.beep() }
        }
    }
}

/// The card the arrow keys picked in the overview.
@MainActor
@Observable
final class OverviewSelection {
    var agentID: String?
    /// Only agents in this state; nil for all of them.
    var filter: Signal?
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
    /// Agent IDs in the order they had when the overview opened. The order
    /// stays put while it's open (answering one agent mustn't slide another
    /// under the pointer); agents that appear later go at the end.
    let order: [String]
    let onJump: (Agent) -> Void
    let onClose: () -> Void
    var selection = OverviewSelection()

    /// Bumped whenever cards may have moved, which disarms answer buttons
    /// for a moment.
    @State private var layoutVersion = 0

    private static let hPad: CGFloat = 56

    /// The bar's order, except that agents waiting on you come first, then
    /// failed ones: they're why you opened it.
    @MainActor
    static func urgencyOrder(_ monitor: AgentMonitor) -> [String] {
        func rank(_ agent: Agent) -> Int {
            switch monitor.signal(for: agent) {
            case .needsYou: return 0
            case .failed: return 1
            default: return 2
            }
        }
        return monitor.agents.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element.id)
    }

    /// The agents in `order`, ones that came later at the end (in the bar's order).
    @MainActor
    static func ordered(_ monitor: AgentMonitor, order: [String]) -> [Agent] {
        let position = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return monitor.agents.enumerated()
            .sorted { (position[$0.element.id] ?? order.count + $0.offset, $0.offset) < (position[$1.element.id] ?? order.count + $1.offset, $1.offset) }
            .map(\.element)
    }

    private var agents: [Agent] { Self.shown(monitor, order: order, filter: selection.filter) }

    /// The agents in `order` that pass the filter.
    @MainActor
    static func shown(_ monitor: AgentMonitor, order: [String], filter: Signal?) -> [Agent] {
        ordered(monitor, order: order).filter { filter == nil || monitor.signal(for: $0) == filter }
    }

    @MainActor
    static func counts(_ monitor: AgentMonitor) -> [Signal: Int] {
        Dictionary(OverviewFilter.order.map { ($0, monitor.count($0)) }, uniquingKeysWith: { a, _ in a })
    }

    /// A picked card the filter hides gives way to the first one shown.
    @MainActor
    static func keepSelectionShown(_ selection: OverviewSelection, monitor: AgentMonitor, order: [String]) {
        let shown = shown(monitor, order: order, filter: selection.filter)
        if !shown.contains(where: { $0.id == selection.agentID }) { selection.agentID = shown.first?.id }
    }

    /// What decides where cards sit: which agents, and which show answers.
    private var layoutKey: String {
        agents.map { agent in
            let options = agent.state == .blocked
                ? (feed.screens[agent.blockID].flatMap { ChoicePrompt.detect(in: $0.texts) }?.options.count ?? -1)
                : 0
            return "\(agent.id):\(options)"
        }.joined(separator: ",")
    }

    /// Only the cards on screen: the filter's hidden ones aren't read.
    private var targets: Set<ScreenTarget> { Set(agents.map(\.screenTarget)) }

    /// The grid for `count` tiles on a screen of `size`, below the header.
    static func grid(count: Int, size: CGSize) -> OverviewGrid.Result {
        OverviewGrid.layout(count: count, width: size.width - hPad * 2, height: size.height - 150)
    }

    /// The agents column by column as the grid shows them, for the arrow keys.
    @MainActor
    static func navigationColumns(monitor: AgentMonitor, order: [String], filter: Signal?, size: CGSize) -> [[String]] {
        let agents = shown(monitor, order: order, filter: filter)
        let columns = grid(count: agents.count, size: size).columns
        return OverviewGrid.columns(count: agents.count, columns: columns).map { $0.map { agents[$0].id } }
    }

    var body: some View {
        let agents = self.agents
        let grid = Self.grid(count: agents.count, size: size)
        let rows = stride(from: 0, to: agents.count, by: grid.columns).map { Array(agents[$0..<min($0 + grid.columns, agents.count)]) }
        let columns = min(grid.columns, max(agents.count, 1))
        let contentWidth = min(size.width - Self.hPad * 2,
                               grid.tileWidth * CGFloat(columns) + OverviewGrid.gap * CGFloat(columns - 1))

        ZStack(alignment: .top) {
            // A dark tint over the panel's frosted glass.
            Color.black.opacity(0.45)
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)
                .accessibilityLabel(L("Close", "关闭"))

            VStack(alignment: .leading, spacing: 26) {
                header
                if agents.isEmpty {
                    Text(monitor.agents.isEmpty
                         ? L("No agent has reported a status yet.", "还没有 agent 上报状态。")
                         : L("No agent in this state right now.", "现在没有这个状态的 agent。"))
                        .font(.title3)
                        .foregroundStyle(.secondary)
                } else {
                    GeometryReader { viewport in
                        ScrollViewReader { scroller in
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: OverviewGrid.gap) {
                                ForEach(rows.indices, id: \.self) { r in
                                    HStack(alignment: .top, spacing: OverviewGrid.gap) {
                                        ForEach(rows[r]) { agent in tile(agent, width: grid.tileWidth) }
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
            .frame(width: contentWidth, alignment: .leading)
            .padding(.top, 52)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .environment(\.colorScheme, .dark)
        .watchingScreens(feed, targets)
        .onChange(of: layoutKey) { layoutVersion += 1 }
        // A picked agent whose state leaves the filter (or that closed) isn't
        // swapped for another: 1–9 would then answer one nobody picked. The
        // arrow keys pick again.
        .onChange(of: agents.map(\.id)) { _, shown in
            if let id = selection.agentID, !shown.contains(id) { selection.agentID = nil }
        }
        .onExitCommand(perform: onClose)
    }

    private var header: some View {
        let counts = Self.counts(monitor)
        return HStack(alignment: .center, spacing: 14) {
            Text(L("All agents", "全部 agent"))
                .font(.system(size: 24, weight: .semibold))
            HStack(spacing: 6) {
                ForEach(OverviewFilter.choices(counts: counts, active: selection.filter), id: \.self) { choice in
                    filterChip(choice, count: choice.map { counts[$0] ?? 0 } ?? monitor.agents.count)
                }
            }
            Spacer()
            HStack(spacing: 14) {
                let shortcut = monitor.settings.overviewShortcut
                Text(shortcut == .off
                     ? L("Esc closes", "Esc 关闭")
                     : L("\(shortcut.label) or Esc closes", "\(shortcut.label) 或 Esc 关闭"))
                Text(L("Tab filters · Arrows pick · Return jumps · 1–9 answer", "Tab 筛选 · 方向键选 · 回车跳过去 · 1–9 回答"))
            }
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
        }
    }

    /// A state with its count; picking it shows only those agents, picking
    /// it again shows all.
    private func filterChip(_ choice: Signal?, count: Int) -> some View {
        let active = selection.filter == choice
        let tint = choice.map { Palette.color($0) } ?? Color.white
        return Button {
            selection.filter = active ? nil : choice
            monitor.settings.overviewFilter = selection.filter
            Self.keepSelectionShown(selection, monitor: monitor, order: order)
        } label: {
            Text("\(choice.map(Self.word) ?? L("All", "全部")) \(count)")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(choice == nil ? (active ? Color.primary : Color.secondary) : tint)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 7).fill(tint.opacity(active ? 0.30 : 0.12)))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(tint.opacity(active ? 0.75 : 0), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(choice == nil ? L("Show all agents", "显示全部 agent") : L("Show only these; again for all", "只看这些；再点一次看全部"))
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

    private func tile(_ agent: Agent, width: CGFloat) -> some View {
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

    /// Which session and tab it's in, like a camera's name on a monitor wall.
    private var location: String {
        [agent.sessionName, agent.windowIndex.map { "Tab \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        let screenHeight = (width * OverviewGrid.aspect).rounded()
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottom) {
                Button(action: onJump) {
                    TerminalView(screen: screen, fontSize: Self.fontSize, reflow: true)
                        .frame(width: width, height: screenHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .topLeading) {
                    Text(location)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.black.opacity(0.72)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.15)))
                        .padding(8)
                        .allowsHitTesting(false)
                }
                // A waiting agent's answers sit over the bottom of its screen,
                // where the prompt they repeat is printed, so every tile
                // stays the same size.
                if allowAnswers, agent.state == .blocked {
                    AgentAnswerArea(agent: agent, screen: screen, feed: feed, compact: true, showsQuestion: true,
                                    activatesApp: false, layoutVersion: layoutVersion)
                        .id(agent.answerIdentity)
                        .padding(10)
                        .frame(width: width, alignment: .leading)
                        .background(Color(white: 0.07).opacity(0.95))
                        .overlay(alignment: .top) {
                            Rectangle().fill(Palette.color(.needsYou).opacity(0.55)).frame(height: 1)
                        }
                }
            }
            .frame(width: width, height: screenHeight, alignment: .bottom)
            .clipped()

            Button(action: onJump) {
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
                    Text(AgentText.subtitle(agent, now: now, session: false, tab: false))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.leading, 17)
                }
                .padding(.horizontal, 12)
                .frame(width: width, height: OverviewGrid.footer, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .help(L("Click to jump to this agent", "点击跳到这个 agent"))
        .accessibilityLabel(L("Jump to \(agent.title)", "跳到 \(agent.title)"))
        .frame(width: width, height: screenHeight + OverviewGrid.footer, alignment: .top)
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
