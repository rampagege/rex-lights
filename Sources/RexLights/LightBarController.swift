import AppKit
import RexLightsCore

@MainActor
final class LightBarController: NSObject, NSWindowDelegate {
    private let panel = FloatingPanel(size: NSSize(width: 60, height: 34))
    private let bar = LightBarView(frame: NSRect(x: 0, y: 0, width: 60, height: 34))
    private let monitor: AgentMonitor
    private let settings: AppSettings
    private let popover: AgentPopover
    private let position = PanelPosition(key: "barOrigin")
    private static let anchorKey = "barAnchor"
    private var anchor: BarAnchor = .screenCenter
    private var isResizing = false
    /// The next resize keeps the left edge, so the caption toggle stays under
    /// the pointer while the caption opens or closes to its right.
    private var keepLeftEdge = false
    /// Set after toggling the caption when the bar's anchor isn't left-pinned:
    /// once the pointer leaves the bar, slide back to `anchor`.
    private var deferredRealign = false
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    /// The light (or caption) under the pointer, which decides what the
    /// popover shows and where it points.
    private var hoverTarget: LightBarView.HoverTarget = .none
    private var retargetTask: Task<Void, Never>?
    private var sizePreviewEnd: Task<Void, Never>?
    /// The pointer went to the overview button (which opens no popover) and
    /// hasn't been on a light or the caption since.
    private var cameFromButton = false

    private var captionIndex = 0
    private var captionTimer: Timer?
    private var captionAgentID: String?

    init(
        monitor: AgentMonitor, settings: AppSettings, feed: ScreenFeed,
        openOverview: @escaping () -> Void, menuProvider: @escaping () -> NSMenu
    ) {
        self.monitor = monitor
        self.settings = settings
        self.popover = AgentPopover(monitor: monitor, feed: feed) { agent in monitor.jump(to: agent) }
        super.init()

        panel.contentView = bar
        panel.delegate = self

        bar.onSelect = { [weak self] agent in
            self?.popover.close()
            self?.monitor.jump(to: agent)
        }
        bar.onClickBackground = { [weak self] in self?.showPopover() }
        bar.onToggleCaption = { [weak self] in
            guard let self else { return }
            keepLeftEdge = true
            if case .left = anchor {
                deferredRealign = false
            } else {
                deferredRealign = true
            }
            settings.captionVisible.toggle()
        }
        bar.onOverview = { [weak self] in
            self?.popover.close()
            openOverview()
        }
        bar.onHover = { [weak self] inside in
            guard let self else { return }
            // Leaving the bar (on the way to the popover) keeps what's shown,
            // even if the pointer crossed a neighbouring light.
            if !inside {
                retargetTask?.cancel()
                if deferredRealign {
                    deferredRealign = false
                    realignToAnchor(animated: true)
                }
            }
            cameFromButton = inside && bar.pointerOnButton
            hoverChanged(inside && !bar.pointerOnButton)
        }
        bar.onHoverTarget = { [weak self] target in self?.hoverTargetChanged(target) }
        bar.onDragEnd = { [weak self] in
            guard let self, self.anchor == .screenCenter else { return }
            self.realignToAnchor(animated: true)
        }
        bar.menuProvider = menuProvider
        bar.onContextMenu = { [weak self] open in self?.popover.contextMenu(open: open) }

        // Back where it was, at the size it had, then resized from there.
        var usedFallback = false
        position.restore(panel) { panel in
            usedFallback = true
            // Top center of the main screen, just under the menu bar.
            let screen = NSScreen.main?.visibleFrame ?? .zero
            return NSPoint(x: (screen.midX - panel.frame.width / 2).rounded(), y: screen.maxY - panel.frame.height - 2)
        }
        if usedFallback {
            anchor = .screenCenter
        } else if let saved = UserDefaults.standard.string(forKey: Self.anchorKey).flatMap(BarAnchor.init(stored:)) {
            anchor = saved
        } else {
            anchor = BarAnchor.from(frame: panel.frame, screen: currentScreenFrame())
        }
        saveAnchor()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.realignToAnchor(animated: false) }
        }
        update()
        applyVisibility()
    }

    deinit {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }

    // MARK: Updates

    private var layout: BarLayout {
        BarLayout(
            ledMinLength: CGFloat(settings.ledMinLength),
            ledMaxLength: CGFloat(settings.ledMaxLength),
            separators: settings.separatorsVisible,
            caption: settings.captionVisible,
            captionWidth: CGFloat(settings.captionWidth),
            ledHeight: CGFloat(settings.ledHeight),
            scale: CGFloat(settings.barScale),
            overviewButton: settings.overviewButton,
            captionToggle: true
        )
    }

    private var overviewHint: String {
        let title = L("All agents' screens", "所有 agent 的画面")
        let shortcut = settings.overviewShortcut
        guard shortcut.key != nil, settings.shortcutProblem == nil else { return title }
        return "\(title)  \(shortcut.label)"
    }

    func update() {
        let items = monitor.visibleAgents.map { LightBarView.Item(agent: $0, signal: monitor.signal(for: $0)) }
        let layout = self.layout
        resize(to: LightBarView.preferredSize(for: items, layout: layout))
        bar.overviewHint = overviewHint
        bar.captionHint = settings.captionVisible ? L("Hide captions", "收起字幕") : L("Show captions", "展开字幕")
        bar.update(items: items, offline: monitor.isOffline, layout: layout, caption: layout.caption ? captionText() : nil)
        scheduleCaptionRotation()
    }

    func applyVisibility() {
        if settings.barVisible {
            panel.orderFrontRegardless()
        } else {
            popover.close()
            panel.orderOut(nil)
        }
    }

    func resetPosition() {
        guard let screen = NSScreen.main?.visibleFrame else { return }
        anchor = .screenCenter
        deferredRealign = false
        saveAnchor()
        isResizing = true
        panel.setFrameOrigin(NSPoint(x: (screen.midX - panel.frame.width / 2).rounded(), y: screen.maxY - panel.frame.height - 2))
        isResizing = false
        position.save(panel)
    }

    private func currentScreenFrame() -> NSRect {
        (panel.screen ?? NSScreen.main)?.visibleFrame ?? panel.frame
    }

    private func saveAnchor() {
        UserDefaults.standard.set(anchor.stored, forKey: Self.anchorKey)
    }

    private func realignToAnchor(animated: Bool) {
        let frame = panel.frame
        let screen = currentScreenFrame()
        let newX = anchor.originX(forWidth: frame.width, screen: screen)
        let top = NSPoint(x: frame.midX, y: frame.maxY - 1)
        let target = ScreenFit.clamp(NSRect(x: newX, y: frame.origin.y, width: frame.width, height: frame.height), anchor: top)
        guard frame != target else { return }
        isResizing = true
        panel.setFrame(target, display: true, animate: animated)
        isResizing = false
        position.save(panel)
    }

    /// Resizes around the stored horizontal anchor so centered bars never drift
    /// across odd-width resizes, caption toggles, edge clamps or display changes.
    private func resize(to size: NSSize) {
        let frame = panel.frame
        let screen = currentScreenFrame()
        let newX: CGFloat
        if keepLeftEdge || deferredRealign {
            keepLeftEdge = false
            newX = frame.minX
        } else {
            newX = anchor.originX(forWidth: size.width, screen: screen)
        }
        // Keep the top edge fixed, and the whole bar on its screen.
        let top = NSPoint(x: frame.midX, y: frame.maxY - 1)
        let target = ScreenFit.clamp(NSRect(x: newX, y: frame.maxY - size.height, width: size.width, height: size.height), anchor: top)
        guard frame != target else { return }
        isResizing = true
        panel.setFrame(target, display: true, animate: false)
        isResizing = false
        bar.frame = NSRect(origin: .zero, size: size)
    }

    func windowDidMove(_ notification: Notification) {
        guard !isResizing else { return }
        deferredRealign = false
        anchor = BarAnchor.from(frame: panel.frame, screen: currentScreenFrame())
        saveAnchor()
        position.save(panel)
    }

    private func showPopover() {
        popover.show(from: bar) { [weak self] in self?.anchorRect() ?? .zero }
    }

    /// Starts (or, with false, cancels) opening the popover after a short hover.
    private func hoverChanged(_ wantsPopover: Bool) {
        popover.hoverChanged(wantsPopover, view: bar) { [weak self] in self?.anchorRect() ?? .zero }
    }

    // MARK: Previews

    /// While the preview size slider in Settings is dragged, the first
    /// light's preview stays open at the size being picked; it goes away a
    /// moment after the slider is let go.
    func previewSizeEditing(_ editing: Bool) {
        sizePreviewEnd?.cancel()
        if editing {
            guard settings.barVisible, settings.hoverPreview, let agent = monitor.visibleAgents.first else { return }
            let id = agent.id
            popover.pin(previewAgentID: id, from: bar) { [weak self] in
                self?.bar.lightRect(for: id) ?? self?.bar.capsuleFrame ?? .zero
            }
        } else {
            sizePreviewEnd = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { return }
                self?.popover.unpin()
            }
        }
    }

    /// Keeps this agent's preview open without a hover (demo recordings).
    func pinPreview(agentID: String) {
        popover.pin(previewAgentID: agentID, from: bar) { [weak self] in
            self?.bar.lightRect(for: agentID) ?? self?.bar.capsuleFrame ?? .zero
        }
    }

    /// The screen the bar is on.
    var screen: NSScreen? { panel.screen }

    private var previewAgentID: String? {
        guard settings.hoverPreview, case let .light(id) = hoverTarget else { return nil }
        return id
    }

    /// The light being previewed, or the whole capsule for the list.
    private func anchorRect() -> NSRect {
        if let id = popover.content.previewAgentID, let rect = bar.lightRect(for: id) { return rect }
        return bar.capsuleFrame
    }

    /// Before the popover opens, the target follows the pointer at once.
    /// Once it's open, switching waits until the pointer rests on another
    /// light for a moment: on the way down to the card it may cross a
    /// neighbour, and the card must not turn into that one's.
    private func hoverTargetChanged(_ target: LightBarView.HoverTarget) {
        guard target != .none else { return }   // gaps keep what's shown
        retargetTask?.cancel()
        // The buttons have tooltips, not the popover: on the way to one, a
        // popover that hasn't opened yet doesn't, and one that's open stays.
        if target == .overviewButton || target == .captionToggle {
            cameFromButton = true
            if !popover.isShown { hoverChanged(false) }
            return
        }
        if cameFromButton {
            cameFromButton = false
            if !popover.isShown { hoverChanged(true) }
        }
        guard popover.isShown else {
            apply(target)
            return
        }
        retargetTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.apply(target)
        }
    }

    private func apply(_ target: LightBarView.HoverTarget) {
        hoverTarget = target
        popover.retarget(previewAgentID: previewAgentID) { [weak self] in self?.anchorRect() ?? .zero }
    }

    // MARK: Caption

    private func captionCandidates() -> [Agent] {
        CaptionPicker.candidates(monitor.agents.map { (agent: $0, signal: monitor.signal(for: $0)) })
    }

    /// The caption for the current rotation slot. Sticks with the agent it
    /// showed last as long as that agent is still a candidate.
    private func captionText() -> NSAttributedString {
        let candidates = captionCandidates()
        guard !candidates.isEmpty else {
            captionAgentID = nil
            return CaptionLayer.string(for: nil, signal: nil, connection: monitor.connection)
        }
        if let id = captionAgentID, let index = candidates.firstIndex(where: { $0.id == id }) {
            captionIndex = index
        } else {
            captionIndex = 0
        }
        let agent = candidates[captionIndex]
        captionAgentID = agent.id
        return CaptionLayer.string(for: agent, signal: monitor.signal(for: agent), connection: monitor.connection)
    }

    /// Moves to the next candidate after the current caption has had time to
    /// scroll through once (at least five seconds).
    private func scheduleCaptionRotation() {
        guard settings.captionVisible, settings.barVisible, captionCandidates().count > 1 else {
            captionTimer?.invalidate()
            captionTimer = nil
            return
        }
        guard captionTimer == nil else { return }
        let delay = max(5, bar.captionCycleDuration + 0.5)
        captionTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.rotateCaption() }
        }
    }

    private func rotateCaption() {
        captionTimer = nil
        let candidates = captionCandidates()
        if !candidates.isEmpty {
            let current = candidates.firstIndex { $0.id == captionAgentID } ?? -1
            captionAgentID = candidates[(current + 1) % candidates.count].id
        }
        update()
    }
}
