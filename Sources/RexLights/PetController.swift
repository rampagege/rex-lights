import AppKit
import RexLightsCore

/// The desktop pet: shows the most urgent state; click to jump to whoever
/// needs you most, hover for the full list.
@MainActor
final class PetController: NSObject, NSWindowDelegate {
    private let panel = FloatingPanel(size: PetView.blobSize)
    private let pet = PetView(frame: NSRect(origin: .zero, size: PetView.blobSize))
    private let monitor: AgentMonitor
    private let settings: AppSettings
    private let library: PetLibrary
    private let popover: AgentPopover
    private let position = PanelPosition(key: "petOrigin")
    private var appliedLook: (skin: UUID?, scale: Double)?
    private var placed = false

    init(monitor: AgentMonitor, settings: AppSettings, library: PetLibrary, menuProvider: @escaping () -> NSMenu) {
        self.monitor = monitor
        self.settings = settings
        self.library = library
        self.popover = AgentPopover(monitor: monitor) { agent in monitor.jump(to: agent) }
        super.init()

        panel.contentView = pet
        panel.delegate = self
        // The pet sits on the desktop, below other floating things.
        panel.level = .floating

        pet.onClick = { [weak self] in self?.clicked() }
        pet.onHover = { [weak self] inside in
            guard let self else { return }
            popover.hoverChanged(inside, view: pet) { [weak self] in self?.pet.bodyFrame ?? .zero }
        }
        pet.menuProvider = menuProvider
        pet.onContextMenu = { [weak self] open in self?.popover.contextMenu(open: open) }

        // Back where it was, at the size it had, then resized around its feet.
        position.restore(panel) { [weak self] panel in
            self?.defaultOrigin(for: panel.frame.size) ?? .zero
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenChanged(_:)), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        placed = true
        applyLook()
        update()
        applyVisibility()
    }

    func update() {
        pet.apply(PetMood(
            signal: monitor.overallSignal,
            offline: monitor.isOffline
        ))
    }

    /// Picks up a new pack, a reloaded pack, or a new scale. Keeps the pet's
    /// feet where they were while the window changes size.
    func applyLook() {
        let look = (skin: library.skin?.id, scale: settings.petScale)
        if let appliedLook, appliedLook.skin == look.skin, appliedLook.scale == look.scale { return }
        appliedLook = look

        popover.close()
        pet.configure(skin: library.skin, scale: CGFloat(settings.petScale))
        let size = pet.preferredSize
        let old = panel.frame
        let feet = NSPoint(x: old.midX, y: old.minY + 1)
        let frame = NSRect(x: (old.midX - size.width / 2).rounded(), y: old.minY, width: size.width, height: size.height)
        panel.setFrame(placed ? ScreenFit.clamp(frame, anchor: feet, visibleOnly: true) : frame, display: true)
        pet.frame = NSRect(origin: .zero, size: size)
        if placed { position.save(panel) }
    }

    func applyVisibility() {
        if settings.petVisible {
            panel.orderFrontRegardless()
        } else {
            popover.close()
            panel.orderOut(nil)
        }
    }

    @objc private func screenChanged(_ notification: Notification) {
        let frame = panel.frame
        let feet = NSPoint(x: frame.midX, y: frame.minY + 1)
        let target = ScreenFit.clamp(frame, anchor: feet, visibleOnly: true)
        guard target != frame else { return }
        popover.close()
        panel.setFrame(target, display: true)
        position.save(panel)
    }

    func resetPosition() {
        panel.setFrameOrigin(defaultOrigin(for: panel.frame.size))
        position.save(panel)
    }

    /// Bottom right of the main screen, above the Dock.
    private func defaultOrigin(for size: NSSize) -> NSPoint {
        let screen = NSScreen.main?.visibleFrame ?? .zero
        return NSPoint(x: screen.maxX - size.width - 24, y: screen.minY + 24)
    }

    func windowDidMove(_ notification: Notification) {
        if placed { position.save(panel) }
    }

    private func clicked() {
        popover.close()
        if let agent = monitor.mostUrgentAgent {
            monitor.jump(to: agent)
        } else {
            popover.show(from: pet) { [weak self] in self?.pet.bodyFrame ?? .zero }
        }
    }
}
