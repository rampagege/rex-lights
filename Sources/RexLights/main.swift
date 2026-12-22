import SwiftUI
import AppKit
import RexLightsCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private lazy var monitor = AgentMonitor(settings: settings)
    private lazy var library = PetLibrary(settings: settings)
    private lazy var feed = ScreenFeed(monitor: monitor)
    private var bar: LightBarController?
    private var overview: OverviewController?
    private var pet: PetController?
    private var statusItem: StatusItemController?
    private var jump: JumpController?
    private let remoteControlHint = RemoteControlHint()
    private lazy var updater = Updater(settings: settings)
    private lazy var settingsWindow = SettingsWindowController(settings: settings, library: library, updater: updater)

    func applicationDidFinishLaunching(_ notification: Notification) {
        if quitIfAlreadyRunning() { return }

        library.start()
        let menu: () -> NSMenu = { [unowned self] in
            MenuBuilder(
                monitor: monitor,
                settings: settings,
                library: library,
                resetPositions: { [weak self] in
                    self?.bar?.resetPosition()
                    self?.pet?.resetPosition()
                },
                openSettings: { [weak self] in self?.settingsWindow.show() },
                openOverview: { [weak self] in self?.overview?.toggle() },
                jumpToWaiting: { [weak self] in self?.jump?.jumpToNext() },
                updater: updater
            ).make()
        }
        overview = OverviewController(monitor: monitor, settings: settings, feed: feed)
        jump = JumpController(monitor: monitor, settings: settings)
        settings.applyShortcuts()
        bar = LightBarController(
            monitor: monitor, settings: settings, feed: feed,
            openOverview: { [weak self] in self?.overview?.toggle() },
            menuProvider: menu
        )
        pet = PetController(monitor: monitor, settings: settings, library: library, menuProvider: menu)
        statusItem = StatusItemController(
            monitor: monitor, menuBuilder: menu, availableUpdate: { [unowned self] in updater.available?.version }
        )
        settingsWindow.onPreviewSizeEditing = { [weak self] editing in self?.bar?.previewSizeEditing(editing) }

        monitor.onRemoteControlRefused = { [remoteControlHint] in remoteControlHint.show() }
        monitor.onChange.append { [weak self] in
            self?.bar?.update()
            self?.pet?.update()
            self?.statusItem?.update()
        }
        library.onSkinChange = { [weak self] in self?.pet?.applyLook() }
        var language = Lang.isChinese
        settings.onChange = { [weak self] in
            guard let self else { return }
            if Lang.isChinese != language {
                language = Lang.isChinese
                settingsWindow.languageChanged()
                library.store.writeGuide()
                statusItem?.update()
            }
            library.refresh()
            pet?.applyLook()
            bar?.applyVisibility()
            pet?.applyVisibility()
            settings.applyShortcuts()
            monitor.recompute()
        }
        let arguments = CommandLine.arguments
        if arguments.contains("--demo") {
            // Made-up agents and screens for README recordings
            // (scripts/readme-media.sh); no Rex, no update checks.
            //   --demo-hold N       stays at second N of the script
            //   --demo-preview ID   keeps that block's hover preview open
            //   --demo-overview     opens the overview on the bar's screen
            func value(_ flag: String) -> String? {
                arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
            }
            monitor.startDemo(hold: value("--demo-hold").flatMap(TimeInterval.init))
            feed.demoScreens = { [unowned self] target in
                monitor.agents.first { $0.paneKey == target.paneKey }.map(DemoScript.screen(for:))
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                guard let self else { return }
                if let block = value("--demo-preview"), let agent = monitor.agents.first(where: { $0.blockID == block }) {
                    bar?.pinPreview(agentID: agent.id)
                }
                if arguments.contains("--demo-overview") { overview?.show(on: bar?.screen) }
            }
        } else {
            monitor.start()
            updater.start()
        }
        updater.onChange = { [weak self] in self?.statusItem?.update() }
        if CommandLine.arguments.contains("--open-settings") { settingsWindow.show() }
        // Debug aid: what "Update and Relaunch" in the menu does, without the click.
        if CommandLine.arguments.contains("--install-update") {
            Task { [updater] in
                await updater.check()
                if let release = updater.available { await updater.install(release) }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
    }

    private func quitIfAlreadyRunning() -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0 != NSRunningApplication.current }
        guard !others.isEmpty else { return false }
        NSApp.terminate(nil)
        return true
    }
}

/// Debug aid: `RexLights --render-preview DIR` connects, waits for the first
/// snapshot, and writes popover.png, bar.png and pets.png to DIR, then exits.
/// Layers are drawn at their resting state, without animation.
@MainActor
final class PreviewRenderer: NSObject, NSApplicationDelegate {
    private let directory: URL
    private let settings = AppSettings()
    private lazy var monitor = AgentMonitor(settings: settings)

    init(directory: URL) { self.directory = directory }

    func applicationDidFinishLaunching(_ notification: Notification) {
        monitor.start()
        Task {
            try? await Task.sleep(for: .seconds(2))
            renderPopover()
            renderBars()
            renderPets()
            renderSettings()
            renderMenuColors()
            renderMenuBarIcons()
            await renderScreens()
            renderRemoteControlHint()
            await renderLanguageSwitch()
            monitor.stop()
            NSApp.terminate(nil)
        }
    }

    private func write(_ image: CGImage, _ name: String) {
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent(name))
    }

    private func renderPopover() {
        let view = AgentListView(monitor: monitor) { _ in }
            .background(Color(nsColor: NSColor(white: 0.16, alpha: 1)))
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        if let image = renderer.cgImage { write(image, "popover.png") }
    }

    /// Draws views' layer trees stacked vertically on a dark backdrop.
    private func renderStack(_ views: [NSView], name: String, capsules: [NSRect?]) {
        let scale: CGFloat = 2
        let width = views.map(\.frame.width).max() ?? 1
        let height = views.map(\.frame.height).reduce(0, +)
        guard let ctx = CGContext(
            data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(NSColor(srgbRed: 0.35, green: 0.45, blue: 0.4, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Layer trees are only assembled once a view is in a window.
        var hosts: [NSWindow] = []
        for view in views {
            let host = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
            host.isReleasedWhenClosed = false
            host.contentView = view
            view.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            hosts.append(host)
        }
        defer { hosts.forEach { $0.close() } }
        var y = height
        for (view, capsule) in zip(views, capsules) {
            y -= view.frame.height
            ctx.saveGState()
            ctx.translateBy(x: 0, y: y)
            if let capsule {
                // The real bar's glass background doesn't render offscreen.
                ctx.setFillColor(NSColor(white: 0.12, alpha: 0.92).cgColor)
                ctx.addPath(CGPath(roundedRect: capsule, cornerWidth: capsule.height / 2, cornerHeight: capsule.height / 2, transform: nil))
                ctx.fillPath()
            }
            view.layer?.render(in: ctx)
            ctx.restoreGState()
        }
        if let image = ctx.makeImage() { write(image, name) }
    }

    private func renderBars() {
        let items = monitor.agents.map { LightBarView.Item(agent: $0, signal: monitor.signal(for: $0)) }
        let candidates = CaptionPicker.candidates(monitor.agents.map { (agent: $0, signal: monitor.signal(for: $0)) })
        let caption = CaptionLayer.string(
            for: candidates.first, signal: candidates.first.map(monitor.signal(for:)), connection: monitor.connection
        )
        let layouts = [
            BarLayout(ledMinLength: 8, ledMaxLength: 20, separators: true, caption: true, captionWidth: 240),
            BarLayout(ledMinLength: 8, ledMaxLength: 20, separators: true, caption: true, captionWidth: 240, overviewButton: true, captionToggle: true),
            BarLayout(ledMinLength: 8, ledMaxLength: 20, separators: true, caption: false, captionWidth: 240, overviewButton: true, captionToggle: true),
            BarLayout(ledMinLength: 8, ledMaxLength: 20, separators: false, caption: false, captionWidth: 240, overviewButton: true),
            BarLayout(ledMinLength: 8, ledMaxLength: 20, separators: true, caption: true, captionWidth: 240, scale: 1.5, overviewButton: true),
            BarLayout(ledMinLength: 8, ledMaxLength: 20, separators: false, caption: false, captionWidth: 240),
            BarLayout(ledMinLength: 8, ledMaxLength: 36, separators: true, caption: false, captionWidth: 240),
            BarLayout(ledMinLength: 8, ledMaxLength: 20, separators: true, caption: true, captionWidth: 240, ledHeight: 12),
            BarLayout(ledMinLength: 8, ledMaxLength: 20, separators: true, caption: true, captionWidth: 240, scale: 1.5),
            BarLayout(ledMinLength: 8, ledMaxLength: 20, separators: true, caption: true, captionWidth: 240, ledHeight: 3, scale: 0.75),
        ]
        var views: [NSView] = []
        var capsules: [NSRect?] = []
        for layout in layouts {
            let view = LightBarView(frame: NSRect(origin: .zero, size: LightBarView.preferredSize(for: items, layout: layout)))
            view.update(items: items, offline: monitor.isOffline, layout: layout, caption: caption)
            // Show the bar as the pointer finds it, toggle included.
            if layout.captionToggle { view.revealControlsForPreview() }
            views.append(view)
            capsules.append(view.capsuleFrame)
        }
        renderStack(views, name: "bar.png", capsules: capsules)
    }

    /// colors.png: per agent, the bar's light next to the menu's dot on a dark
    /// and a light menu, plus the menu bar icon on both — they should agree.
    private func renderMenuColors() {
        let rows = monitor.agents.map { (agent: $0, signal: monitor.signal(for: $0)) }
        let rowHeight: CGFloat = 22, width: CGFloat = 520
        let height = CGFloat(rows.count) * rowHeight + 44
        let image = NSImage(size: NSSize(width: width, height: height), flipped: true) { _ in
            NSColor(white: 0.12, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 120, height: height).fill()
            NSColor(white: 0.20, alpha: 1).setFill()
            NSRect(x: 120, y: 0, width: 60, height: height).fill()
            NSColor(white: 0.95, alpha: 1).setFill()
            NSRect(x: 180, y: 0, width: 60, height: height).fill()
            NSColor(white: 0.20, alpha: 1).setFill()
            NSRect(x: 240, y: 0, width: width - 240, height: height).fill()
            let header: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.gray]
            for (x, text) in [(8.0, "bar"), (128.0, "menu dark"), (188.0, "menu light")] {
                NSAttributedString(string: text, attributes: header).draw(at: NSPoint(x: x, y: 4))
            }
            for (i, row) in rows.enumerated() {
                let y = 22 + CGFloat(i) * rowHeight
                Palette.nsColor(row.signal, state: row.agent.state).setFill()
                NSBezierPath(roundedRect: NSRect(x: 20, y: y + 8, width: 40, height: 6), xRadius: 3, yRadius: 3).fill()
                for (x, appearance) in [(140.0, NSAppearance.Name.darkAqua), (200.0, .aqua)] {
                    NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
                        Palette.menuBarColor(row.signal, state: row.agent.state).setFill()
                        NSBezierPath(ovalIn: NSRect(x: x, y: y + 6, width: 10, height: 10)).fill()
                    }
                }
                NSAttributedString(
                    string: "\(Palette.label(for: row.agent, signal: row.signal))  \(row.agent.title)",
                    attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.white]
                ).draw(at: NSPoint(x: 250, y: y + 3))
            }
            return true
        }
        var counts: [Signal: Int] = [:]
        for row in rows { counts[row.signal, default: 0] += 1 }
        let icon = StatusItemController.icon(MenuBarSummary.icon(counts: counts), offline: false)
        let sheet = NSImage(size: NSSize(width: width, height: height + 40), flipped: false) { _ in
            image.draw(in: NSRect(x: 0, y: 40, width: width, height: height))
            for (x, appearance, background) in [(8.0, NSAppearance.Name.darkAqua, NSColor(white: 0.15, alpha: 1)),
                                                (130.0, .aqua, NSColor(white: 0.93, alpha: 1))] {
                background.setFill()
                NSRect(x: x, y: 4, width: 110, height: 32).fill()
                NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
                    icon.draw(in: NSRect(x: x + 10, y: 4, width: icon.size.width * 2, height: icon.size.height * 2))
                }
            }
            return true
        }
        if let tiff = sheet.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("colors.png"))
        }
    }

    /// menubar.png: the menu bar icon in each state, on a dark and a light
    /// menu bar, at 2×.
    private func renderMenuBarIcons() {
        typealias Icon = MenuBarSummary.Icon
        let cases: [(icon: Icon, offline: Bool, update: Bool)] = [
            (Icon(lit: false), false, false),
            (Icon(lit: true), false, false),
            (Icon(lit: true, badge: .needsYou, count: 2), false, false),
            (Icon(lit: true, badge: .needsYou, count: 12), false, false),
            (Icon(lit: true, badge: .failed, count: 1), false, false),
            (Icon(lit: true, badge: .finished, count: 3), false, false),
            (Icon(lit: true), true, false),
            (Icon(lit: true), false, true),
            (Icon(lit: true, badge: .needsYou, count: 1), false, true),
        ]
        let icons = cases.map { StatusItemController.icon($0.icon, offline: $0.offline, updateAvailable: $0.update) }
        let rowHeight: CGFloat = 40, columnWidth: CGFloat = 200
        let size = NSSize(width: columnWidth * 2, height: rowHeight * CGFloat(icons.count))
        let sheet = NSImage(size: size, flipped: true) { _ in
            for (column, appearance, background) in [(0, NSAppearance.Name.darkAqua, NSColor(white: 0.16, alpha: 1)),
                                                     (1, .aqua, NSColor(white: 0.93, alpha: 1))] {
                background.setFill()
                NSRect(x: CGFloat(column) * columnWidth, y: 0, width: columnWidth, height: size.height).fill()
                NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
                    for (row, icon) in icons.enumerated() {
                        icon.draw(in: NSRect(x: CGFloat(column) * columnWidth + 12, y: CGFloat(row) * rowHeight + 4,
                                             width: icon.size.width * 2, height: icon.size.height * 2))
                    }
                }
            }
            return true
        }
        if let tiff = sheet.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("menubar.png"))
        }

        // menubar-1x.png: the same icons rasterized at 1× (like a non-Retina
        // display) on a dark bar, then enlarged 8× with no smoothing.
        let zoom = 8
        let widest = Int(icons.map(\.size.width).max() ?? 1) + 4
        let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: widest, pixelsHigh: 20 * icons.count, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        pixels.size = NSSize(width: widest, height: 20 * icons.count)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: pixels)
        NSColor(srgbRed: 0.16, green: 0.30, blue: 0.75, alpha: 1).setFill()   // a blue menu bar, like the user's
        NSRect(x: 0, y: 0, width: widest, height: 20 * icons.count).fill()
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            for (row, icon) in icons.enumerated() {
                icon.draw(in: NSRect(x: 2, y: 20 * (icons.count - 1 - row) + 1, width: Int(icon.size.width), height: Int(icon.size.height)))
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        let big = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: widest * zoom, pixelsHigh: 20 * icons.count * zoom, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let bigContext = NSGraphicsContext(bitmapImageRep: big)!
        bigContext.imageInterpolation = .none
        NSGraphicsContext.current = bigContext
        pixels.draw(in: NSRect(x: 0, y: 0, width: widest * zoom, height: 20 * icons.count * zoom))
        NSGraphicsContext.restoreGraphicsState()
        try? big.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("menubar-1x.png"))
    }

    /// language-switch.png: the same live views before and after changing the
    /// language setting, to check that they re-render without being rebuilt.
    private func renderLanguageSwitch() async {
        let library = PetLibrary(settings: settings)
        let original = settings.language
        settings.language = .chinese
        let views: [NSView] = [
            NSHostingView(rootView: SettingsView(settings: settings, library: library, tab: .general).environment(\.colorScheme, .dark)),
            NSHostingView(rootView: AgentListView(monitor: monitor) { _ in }.environment(\.colorScheme, .dark)),
        ]
        var windows: [NSWindow] = []
        for view in views {
            view.frame = NSRect(origin: .zero, size: view.fittingSize)
            let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = view
            windows.append(window)
        }
        func snapshot() -> [NSBitmapImageRep] {
            views.compactMap { view in
                view.frame.size = view.fittingSize
                view.layoutSubtreeIfNeeded()
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
                view.cacheDisplay(in: view.bounds, to: rep)
                return rep
            }
        }
        let before = snapshot()
        settings.language = .english
        try? await Task.sleep(for: .milliseconds(300))   // let SwiftUI pick up the change
        let after = snapshot()
        settings.language = original
        windows.forEach { $0.close() }

        let reps = before + after
        let cellWidth = reps.map(\.size.width).max() ?? 1
        let top = before.map(\.size.height).max() ?? 0, bottom = after.map(\.size.height).max() ?? 0
        let size = NSSize(width: cellWidth * 2 + 16, height: top + bottom + 16)
        let sheet = NSImage(size: size, flipped: false) { _ in
            NSColor(white: 0.3, alpha: 1).setFill()
            NSRect(origin: .zero, size: size).fill()
            for (i, rep) in before.enumerated() {
                rep.draw(in: NSRect(x: CGFloat(i) * (cellWidth + 16), y: size.height - rep.size.height, width: rep.size.width, height: rep.size.height))
            }
            for (i, rep) in after.enumerated() {
                rep.draw(in: NSRect(x: CGFloat(i) * (cellWidth + 16), y: bottom - rep.size.height, width: rep.size.width, height: rep.size.height))
            }
            return true
        }
        if let tiff = sheet.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("language-switch.png"))
        }
    }

    /// preview.png: the hover card for the most urgent agent (or the
    /// first), and overview.png: the overview at 1440×900. Both read the
    /// agents' real screens.
    private func renderScreens() async {
        let feed = ScreenFeed(monitor: monitor)
        let token = feed.watch(Set(monitor.agents.map(\.screenTarget)))
        await feed.refresh()
        defer { feed.unwatch(token) }

        func snapshot(_ view: NSView, _ name: String) {
            view.frame = NSRect(origin: .zero, size: view.fittingSize.width > 0 ? view.fittingSize : view.frame.size)
            let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            defer { window.close() }
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent(name))
        }

        if let agent = monitor.mostUrgentAgent ?? monitor.agents.first {
            let visible = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
            let card = AgentPreviewCard(monitor: monitor, feed: feed, agentID: agent.id, screenSize: visible) { _ in }
                .background(Color(nsColor: NSColor(white: 0.16, alpha: 1)))
                .environment(\.colorScheme, .dark)
            snapshot(NSHostingView(rootView: card), "preview.png")
        }
        let size = CGSize(width: 1440, height: 900)
        let overview = NSHostingView(rootView: OverviewView(monitor: monitor, feed: feed, size: size, order: monitor.urgencyOrder(), onJump: { _ in }, onClose: {})
            .background(Color(nsColor: NSColor(srgbRed: 0.2, green: 0.24, blue: 0.3, alpha: 1))))
        overview.frame = NSRect(origin: .zero, size: size)
        snapshot(overview, "overview.png")

        // And at the size of the main screen, the way it opens there.
        if let main = NSScreen.main?.frame.size, main != size {
            let full = NSHostingView(rootView: OverviewView(monitor: monitor, feed: feed, size: main, order: monitor.urgencyOrder(), onJump: { _ in }, onClose: {})
                .background(Color(nsColor: NSColor(srgbRed: 0.2, green: 0.24, blue: 0.3, alpha: 1))))
            full.frame = NSRect(origin: .zero, size: main)
            snapshot(full, "overview-main.png")
        }
    }

    /// hint-dark.png and hint-light.png: the Remote Control hint.
    private func renderRemoteControlHint() {
        for (name, file) in [(NSAppearance.Name.darkAqua, "hint-dark.png"), (.aqua, "hint-light.png")] {
            let backdrop = name == .darkAqua ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.9, alpha: 1)
            let view = NSHostingView(rootView: RemoteControlHintView(openSettings: {}, close: {})
                .padding(16)
                .background(Color(nsColor: backdrop)))
            view.frame = NSRect(origin: .zero, size: view.fittingSize)
            let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: name)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            defer { window.close() }
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent(file))
        }
    }

    /// Each settings tab, side by side, in settings.png.
    private func renderSettings() {
        let library = PetLibrary(settings: settings)
        library.refresh()
        let images: [NSBitmapImageRep] = SettingsTab.allCases.compactMap { tab in
            let host = NSHostingView(rootView: SettingsView(settings: settings, library: library, tab: tab)
                .environment(\.colorScheme, .dark))
            host.frame = NSRect(origin: .zero, size: SettingsView.size)
            // The real window's style, so the title bar insets match.
            let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
            SettingsWindowController.style(window)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            window.setContentSize(SettingsView.size)
            host.layoutSubtreeIfNeeded()
            defer { window.close() }
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
            host.cacheDisplay(in: host.bounds, to: rep)
            return rep
        }
        let gap: CGFloat = 16
        let size = NSSize(
            width: images.map(\.size.width).reduce(0, +) + gap * CGFloat(max(images.count - 1, 0)),
            height: images.map(\.size.height).max() ?? 0
        )
        let sheet = NSImage(size: size, flipped: false) { _ in
            NSColor(white: 0.3, alpha: 1).setFill()
            NSRect(origin: .zero, size: size).fill()
            var x: CGFloat = 0
            for rep in images {
                rep.draw(in: NSRect(x: x, y: size.height - rep.size.height, width: rep.size.width, height: rep.size.height))
                x += rep.size.width + gap
            }
            return true
        }
        if let tiff = sheet.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("settings.png"))
        }
    }

    /// One row for the blob, one for each pet pack, as the app would draw them.
    private func renderPets() {
        let moods: [PetMood] = [.sleeping, .working, .needsYou, .failed, .happy, .offline]
        let store = PetPackStore()
        let skins: [PetSkin?] = [nil] + store.packNames().compactMap { try? PetImages.loadSkin($0, store: store) }
        let rows: [NSView] = skins.map { skin in
            let probe = PetView(frame: .zero)
            probe.configure(skin: skin, scale: 1)
            let size = probe.preferredSize
            let row = NSView(frame: NSRect(x: 0, y: 0, width: size.width * CGFloat(moods.count), height: size.height))
            row.wantsLayer = true
            for (i, mood) in moods.enumerated() {
                let pet = PetView(frame: NSRect(x: size.width * CGFloat(i), y: 0, width: size.width, height: size.height))
                pet.configure(skin: skin, scale: 1)
                pet.apply(mood)
                row.addSubview(pet)
            }
            return row
        }
        renderStack(rows, name: "pets.png", capsules: rows.map { _ in nil })
    }
}

let arguments = CommandLine.arguments
if arguments.dropFirst().first == "mcp" {
    MCPServer().run()
    exit(0)
}
if arguments.dropFirst().first == "pet-preview" {
    // RexLights pet-preview NAME OUT.png
    guard arguments.count == 4 else {
        FileHandle.standardError.write(Data("usage: RexLights pet-preview NAME OUT.png\n".utf8))
        exit(2)
    }
    do {
        let skin = try PetImages.loadSkin(arguments[2], store: PetPackStore())
        try PetPreview.png(skin)?.write(to: URL(fileURLWithPath: arguments[3]))
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
        exit(1)
    }
}
if arguments.dropFirst().first == "app-icon", arguments.count == 3 {
    // RexLights app-icon OUT.iconset: the app icon at every size, drawn by
    // BrandMark. scripts/build-app.sh makes AppIcon.icns from it.
    do {
        try AppIconArt.writeIconset(to: URL(fileURLWithPath: arguments[2]))
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
        exit(1)
    }
}
if arguments.dropFirst().first == "readme-icon", arguments.count == 3 {
    // RexLights readme-icon OUT.png: the menu bar icon as the demo shows it
    // while one agent needs you, drawn by the same code at 2× on a dark menu
    // bar. Used by scripts/readme-media.sh.
    let now = Date()
    var counts: [Signal: Int] = [:]
    for agent in DemoScript.agents(at: 6, start: now) {
        counts[SignalPolicy().signal(for: agent, now: now, acknowledgedAt: nil), default: 0] += 1
    }
    let icon = StatusItemController.icon(MenuBarSummary.icon(counts: counts), offline: false)
    let size = NSSize(width: ceil(icon.size.width) + 24, height: 24)
    let pixels = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    pixels.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: pixels)
    NSColor(white: 0.13, alpha: 1).setFill()
    NSRect(origin: .zero, size: size).fill()
    NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
        icon.draw(in: NSRect(x: 12, y: (size.height - icon.size.height) / 2, width: icon.size.width, height: icon.size.height))
    }
    NSGraphicsContext.restoreGraphicsState()
    try? pixels.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: arguments[2]))
    exit(0)
}
// Release tooling, used by scripts/release.sh.
switch arguments.dropFirst().first {
case "release-keygen":
    exit(ReleaseTool.keygen())
case "release-sign" where arguments.count > 2:
    exit(ReleaseTool.sign(arguments[2]))
case "check-update":
    // Finds the latest release, downloads and checks it, installs nothing.
    Task {
        do {
            guard let release = try await Updater.latest() else {
                print("no release yet")
                exit(0)
            }
            print("latest \(release.version), this is \(Updater.currentVersion)")
            let app = try await Updater.download(release)
            print("downloaded and verified: \(app.path)")
            exit(0)
        } catch {
            print("failed: \(error.localizedDescription)")
            exit(1)
        }
    }
    dispatchMain()
default:
    break
}

if arguments.dropFirst().first == "screen-dump" {
    // RexLights screen-dump SESSION BLOCK: prints the screen as the previews
    // read it, and the prompt found on it. A debugging aid.
    guard arguments.count == 4, let url = RexCLI.locate() else {
        FileHandle.standardError.write(Data("usage: RexLights screen-dump SESSION BLOCK\n".utf8))
        exit(2)
    }
    let target = ScreenTarget(sessionID: arguments[2], blockID: arguments[3])
    Task {
        do {
            let data = try await RexCLI(executable: url).run(["do", "-", "--json"], stdin: Data(RexScripts.screens([target]).utf8))
            guard let screen = try RexParser.parseScreens(data)[target.blockID] else {
                FileHandle.standardError.write(Data("no screen\n".utf8))
                exit(1)
            }
            print("rows \(screen.rows), columns \(screen.columns), lines \(screen.lines.count)")
            print("foreground \(screen.foregroundPID.map(String.init) ?? "-"), owners \(screen.owners.sorted { $0.key < $1.key })")
            screen.texts.forEach { print($0) }
            if let prompt = ChoicePrompt.detect(in: screen.texts) {
                print("PROMPT question=\(prompt.question ?? "-") selected=\(prompt.selected)")
                prompt.options.forEach { print("  \($0.number). \($0.label)") }
            } else {
                print("PROMPT none")
            }
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
}

if arguments.dropFirst().first == "answer" {
    // RexLights answer SESSION BLOCK [--record ID] choose N | reply TEXT | open codex:
    // answers a terminal the way the preview buttons do, checks included.
    // The record defaults to the one whose process is in front. A debugging aid.
    var rest = Array(arguments.dropFirst(2))
    var record: String?
    if let flag = rest.firstIndex(of: "--record"), flag + 1 < rest.count {
        record = rest[flag + 1]
        rest.removeSubrange(flag...flag + 1)
    }
    guard rest.count == 4, ["choose", "reply", "open"].contains(rest[2]), let url = RexCLI.locate() else {
        FileHandle.standardError.write(Data("usage: RexLights answer SESSION BLOCK [--record ID] choose N | reply TEXT | open codex\n".utf8))
        exit(2)
    }
    let cli = RexCLI(executable: url)
    let target = ScreenTarget(sessionID: rest[0], blockID: rest[1])
    Task {
        let feed = ScreenFeed { _ in cli }
        let screen = await feed.readNow(target)
        guard let recordID = record ?? screen?.recordInFront else {
            print(screen == nil ? "can't read the screen" : "no single record's process is in front; pass --record ID")
            exit(1)
        }
        var agent = Agent(
            sessionID: target.sessionID, sessionLabel: "test", windowID: nil, windowIndex: nil,
            blockID: target.blockID, recordID: recordID, state: .blocked, app: nil, title: "test",
            msg: nil, kind: nil, progress: nil, updatedAt: nil
        )
        // On Codex's opened questions "Other" is a text field.
        agent.asksWhileWorking = rest[2] == "open" || screen?.texts.contains { $0.contains("⇧→ main prompt") } == true
        let result: ScreenFeed.SendResult
        if rest[2] == "open" {
            result = await feed.openQuestions(agent: agent, owner: screen?.owners[recordID])
        } else if rest[2] == "choose" {
            guard let n = Int(rest[3]), let screen, let prompt = ChoicePrompt.detect(in: screen.texts) else {
                print("no prompt on screen")
                exit(1)
            }
            result = await feed.choose(n - 1, of: prompt, agent: agent, owner: screen.owners[recordID])
        } else {
            result = await feed.reply(rest[3], agent: agent, owner: screen?.owners[recordID])
        }
        print("\(result)")
        exit(result == .sent ? 0 : 1)
    }
    dispatchMain()
}

let app = NSApplication.shared
if let flag = arguments.firstIndex(of: "--render-preview"), flag + 1 < arguments.count {
    let renderer = PreviewRenderer(directory: URL(fileURLWithPath: arguments[flag + 1]))
    app.delegate = renderer
    app.setActivationPolicy(.prohibited)
    app.run()
} else {
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
