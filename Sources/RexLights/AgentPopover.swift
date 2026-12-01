import AppKit
import RexLightsCore
import SwiftUI

/// The agent list that opens when hovering over the bar or the pet, and
/// closes once the pointer has left both the anchor window and the popover.
@MainActor
final class AgentPopover: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private var hoverTask: Task<Void, Never>?
    private var closeTimer: Timer?
    private var outsideSince: Date?
    private weak var anchorView: NSView?
    private var anchorRect: () -> NSRect = { .zero }
    /// True while a right-click menu is open: one popup at a time.
    private var suppressed = false

    init(monitor: AgentMonitor, onSelect: @escaping (Agent) -> Void) {
        super.init()
        let host = NSHostingController(rootView: AgentListView(monitor: monitor) { [weak self] agent in
            self?.close()
            onSelect(agent)
        })
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .applicationDefined
        popover.animates = true
        popover.delegate = self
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

    func show(from view: NSView, rect: @escaping () -> NSRect) {
        guard !suppressed, !popover.isShown, let window = view.window, window.isVisible else { return }
        anchorView = view
        anchorRect = rect
        let screen = window.screen?.visibleFrame ?? .zero
        // Open toward the larger part of the screen.
        let edge: NSRectEdge = window.frame.midY > screen.midY ? .minY : .maxY
        popover.show(relativeTo: rect(), of: view, preferredEdge: edge)
        startCloseTimer()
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
        if inAnchor || inPopover {
            outsideSince = nil
        } else if let since = outsideSince {
            if Date().timeIntervalSince(since) > 0.45 { close() }
        } else {
            outsideSince = Date()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        closeTimer?.invalidate()
        closeTimer = nil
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
