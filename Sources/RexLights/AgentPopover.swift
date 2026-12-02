import AppKit
import Carbon.HIToolbox
import Observation
import RexLightsCore
import SwiftUI

/// What the hover popover shows: the agent list, or one agent's screen.
@MainActor
@Observable
final class PopoverContent {
    /// Set while the pointer rests on a light and previews are on.
    var previewAgentID: String?
    /// The visible area of the screen the popover opens on; the preview
    /// card never grows past it.
    var screenSize = CGSize(width: 1440, height: 900)
}

/// The popover's root: switches between the list and a preview card.
struct BarPopoverView: View {
    let monitor: AgentMonitor
    let feed: ScreenFeed?
    let content: PopoverContent
    let onSelect: (Agent) -> Void
    let onClose: () -> Void

    var body: some View {
        Group {
            if let id = content.previewAgentID, let feed {
                AgentPreviewCard(monitor: monitor, feed: feed, agentID: id, screenSize: content.screenSize, onJump: onSelect)
            } else {
                AgentListView(monitor: monitor, onSelect: onSelect)
            }
        }
        .onExitCommand(perform: onClose)
    }
}

/// The popover that opens when hovering over the bar or the pet: the agent
/// list, or (over a light) that agent's live screen. It closes once the
/// pointer has left both the anchor window and the popover, unless someone
/// is typing a reply in it.
@MainActor
final class AgentPopover: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    let content = PopoverContent()
    private var hoverTask: Task<Void, Never>?
    private var closeTimer: Timer?
    private var outsideSince: Date?
    private weak var anchorView: NSView?
    private var anchorRect: () -> NSRect = { .zero }
    /// True while a right-click menu is open: one popup at a time.
    private var suppressed = false
    private var resignObserver: NSObjectProtocol?
    /// What to show when the popover opens. The content only follows it
    /// while the popover is shown: a hidden card would keep reading screens.
    private var pendingPreviewAgentID: String?
    /// Held open from elsewhere (the size slider in Settings), wherever the
    /// pointer is.
    private var pinned = false
    private let monitor: AgentMonitor
    private let feed: ScreenFeed?
    /// 1–9 while the pointer is on a preview showing a prompt: pressing one
    /// picks that option. Hot keys, so the app you're in keeps the keyboard;
    /// they're let go the moment the pointer leaves.
    private let digitKeys = (1...9).map { GlobalHotKey(id: UInt32(100 + $0)) }
    private var digitsFor: (agentID: String, count: Int)?

    init(monitor: AgentMonitor, feed: ScreenFeed? = nil, onSelect: @escaping (Agent) -> Void) {
        self.monitor = monitor
        self.feed = feed
        super.init()
        for (i, key) in digitKeys.enumerated() {
            key.action = { [weak self] in self?.answer(i) }
        }
        let host = NSHostingController(rootView: BarPopoverView(
            monitor: monitor, feed: feed, content: content,
            onSelect: { [weak self] agent in
                self?.close()
                onSelect(agent)
            },
            onClose: { [weak self] in self?.close() }
        ))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .applicationDefined
        popover.animates = true
        popover.delegate = self

        // Clicking another app ends a reply in progress.
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isTyping else { return }
                self.close()
            }
        }
    }

    var isShown: Bool { popover.isShown }

    /// Opens after a short hover; leaving before then cancels it.
    func hoverChanged(_ inside: Bool, view: NSView, rect: @escaping () -> NSRect) {
        hoverTask?.cancel()
        guard inside, !suppressed else { return }
        hoverTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.show(from: view, rect: rect)
        }
    }

    /// Switches between the list (nil) and an agent's preview, and moves the
    /// popover's arrow to `rect`. Ignored while a reply is being typed.
    func retarget(previewAgentID: String?, rect: @escaping () -> NSRect) {
        guard !isTyping, !pinned else { return }
        anchorRect = rect
        pendingPreviewAgentID = previewAgentID
        guard popover.isShown else { return }
        if content.previewAgentID != previewAgentID { content.previewAgentID = previewAgentID }
        popover.positioningRect = rect()
    }

    func show(from view: NSView, rect: @escaping () -> NSRect) {
        guard !suppressed, !popover.isShown, let window = view.window, window.isVisible else { return }
        anchorView = view
        anchorRect = rect
        content.previewAgentID = pendingPreviewAgentID
        let screen = window.screen?.visibleFrame ?? .zero
        if screen.width > 0 { content.screenSize = screen.size }
        // Open toward the larger part of the screen.
        let edge: NSRectEdge = window.frame.midY > screen.midY ? .minY : .maxY
        popover.show(relativeTo: rect(), of: view, preferredEdge: edge)
        startCloseTimer()
    }

    /// Shows an agent's preview and keeps it open, wherever the pointer is,
    /// until `unpin()`.
    func pin(previewAgentID: String, from view: NSView, rect: @escaping () -> NSRect) {
        hoverTask?.cancel()
        pinned = true
        anchorRect = rect
        pendingPreviewAgentID = previewAgentID
        if popover.isShown {
            content.previewAgentID = previewAgentID
            popover.positioningRect = rect()
        } else {
            show(from: view, rect: rect)
        }
    }

    /// Back to closing once the pointer is away from the bar and the popover.
    func unpin() {
        pinned = false
    }

    /// Closes the list while a right-click menu is open and keeps it closed
    /// until the menu goes away.
    func contextMenu(open: Bool) {
        suppressed = open
        if open { close() }
    }

    func close() {
        hoverTask?.cancel()
        closeTimer?.invalidate()
        closeTimer = nil
        if popover.isShown { popover.performClose(nil) }
    }

    /// A reply field in the popover has the keyboard.
    private var isTyping: Bool {
        guard popover.isShown, let window = popover.contentViewController?.view.window else { return false }
        return window.isKeyWindow && window.firstResponder is NSTextView
    }

    private func startCloseTimer() {
        closeTimer?.invalidate()
        outsideSince = nil
        closeTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPointer() }
        }
    }

    private func checkPointer() {
        guard popover.isShown else {
            closeTimer?.invalidate()
            closeTimer = nil
            return
        }
        let point = NSEvent.mouseLocation
        let inAnchor = anchorView?.window?.frame.contains(point) ?? false
        let inPopover = popover.contentViewController?.view.window?.frame.insetBy(dx: -6, dy: -6).contains(point) ?? false
        updateDigits(inPopover: inPopover)
        if inAnchor || inPopover || isTyping || pinned {
            outsideSince = nil
        } else if let since = outsideSince {
            if Date().timeIntervalSince(since) > 0.45 { close() }
        } else {
            outsideSince = Date()
        }
    }

    // MARK: Number keys

    /// The prompt on the previewed agent's screen, if answering is on.
    /// The waiting agent in the preview, its prompt, and the process that
    /// shows it.
    private var previewPrompt: (agent: Agent, prompt: ChoicePrompt, owner: Int?)? {
        guard let feed, monitor.settings.allowAnswers, let id = content.previewAgentID,
              let agent = monitor.agents.first(where: { $0.id == id }), agent.state == .blocked,
              let screen = feed.screens[agent.blockID], screen.inFront(record: agent.recordID),
              let prompt = ChoicePrompt.detect(in: screen.texts)
        else { return nil }
        return (agent, prompt, screen.owners[agent.recordID])
    }

    private func updateDigits(inPopover: Bool) {
        let wanted = inPopover && !isTyping ? previewPrompt.map { ($0.agent.id, min($0.prompt.options.count, 9)) } : nil
        guard wanted?.0 != digitsFor?.agentID || wanted?.1 != digitsFor?.count else { return }
        digitKeys.forEach { $0.unregister() }
        digitsFor = nil
        guard let (id, count) = wanted else { return }
        for key in digitKeys.prefix(count) {
            key.register(keyCode: UInt32([kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                                          kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9][digitKeys.firstIndex { $0 === key }!]),
                         modifiers: 0)
        }
        digitsFor = (id, count)
    }

    /// Same checks as the buttons: the prompt must still be the one on screen.
    private func answer(_ index: Int) {
        guard let feed, let (agent, prompt, owner) = previewPrompt, prompt.options.indices.contains(index) else {
            NSSound.beep()
            return
        }
        Task {
            if await feed.choose(index, of: prompt, agent: agent, owner: owner) != .sent { NSSound.beep() }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        digitKeys.forEach { $0.unregister() }
        digitsFor = nil
        closeTimer?.invalidate()
        closeTimer = nil
        // Stop reading the screen; the next hover decides what to show.
        content.previewAgentID = nil
        pendingPreviewAgentID = nil
    }
}

/// A borderless panel that floats above other windows on every Space and
/// never takes focus from the app you're using.
final class FloatingPanel: NSPanel {
    init(size: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = true
        isReleasedWhenClosed = false
        // Lets views follow the pointer (which light it's on).
        acceptsMouseMovedEvents = true
        // Rex Lights is rarely the active app; its tooltips should still show.
        allowsToolTipsWhenApplicationIsInactive = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Keeps floating panels whole on one screen. A frame that straddles two
/// displays gets moved by the window server — sometimes onto a different
/// display entirely — so every programmatic move goes through here.
@MainActor
enum ScreenFit {
    /// `rect`, moved (not resized) to lie inside the screen under `anchor`, or
    /// the screen it overlaps most. The whole screen counts, menu bar and Dock
    /// areas included: people park the bar over the menu bar on purpose.
    static func clamp(_ rect: NSRect, anchor: NSPoint) -> NSRect {
        let screens = NSScreen.screens
        let screen = screens.first { $0.frame.contains(anchor) }
            ?? screens.max { overlap($0.frame, rect) < overlap($1.frame, rect) }
        guard let area = screen?.frame else { return rect }
        var r = rect
        r.origin.x = max(area.minX, min(r.minX, area.maxX - r.width))
        r.origin.y = max(area.minY, min(r.minY, area.maxY - r.height))
        return r
    }

    private static func overlap(_ a: NSRect, _ b: NSRect) -> CGFloat {
        let i = a.intersection(b)
        return i.isNull ? 0 : i.width * i.height
    }
}

/// Remembers a panel's frame across launches. The whole frame is kept, not
/// just the origin: a panel whose size changed since (a scaled bar, a bigger
/// pet) goes back exactly where it was, and its owner then resizes it around
/// its own anchor — the bar's top edge, the pet's feet.
@MainActor
struct PanelPosition {
    let key: String

    func restore(_ panel: NSPanel, fallback: (NSPanel) -> NSPoint) {
        if let saved = UserDefaults.standard.string(forKey: key) {
            var frame = NSRectFromString(saved)
            if frame.width <= 0 || frame.height <= 0 {
                // Saved by an older version: origin only.
                frame = NSRect(origin: NSPointFromString(saved), size: panel.frame.size)
            }
            if NSScreen.screens.contains(where: { $0.frame.insetBy(dx: -4, dy: -4).intersects(frame) }) {
                panel.setFrame(ScreenFit.clamp(frame, anchor: NSPoint(x: frame.midX, y: frame.midY)), display: false)
                return
            }
        }
        panel.setFrameOrigin(fallback(panel))
        save(panel)
    }

    func save(_ panel: NSPanel) {
        UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: key)
    }
}
