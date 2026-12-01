import SwiftUI
import AppKit
import RexLightsCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private lazy var monitor = AgentMonitor(settings: settings)
    private lazy var library = PetLibrary(settings: settings)
    private var bar: LightBarController?
    private var pet: PetController?
    private var statusItem: StatusItemController?
    private lazy var settingsWindow = SettingsWindowController(settings: settings, library: library)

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
                openSettings: { [weak self] in self?.settingsWindow.show() }
            ).make()
        }
        bar = LightBarController(monitor: monitor, settings: settings, menuProvider: menu)
        pet = PetController(monitor: monitor, settings: settings, library: library, menuProvider: menu)
        statusItem = StatusItemController(monitor: monitor, menuBuilder: menu)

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
            monitor.recompute()
        }
        monitor.start()
        if CommandLine.arguments.contains("--open-settings") { settingsWindow.show() }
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
        let icon = StatusItemController.icon(segments: MenuBarSummary.segments(counts: counts, showIdle: true), offline: false)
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
        typealias Seg = MenuBarSummary.Segment
        let cases: [(segments: [Seg], offline: Bool)] = [
            ([], false),
            ([Seg(signal: .resting, count: 6)], false),
            ([Seg(signal: .working, count: 1), Seg(signal: .resting, count: 5)], false),
            ([Seg(signal: .needsYou, count: 2), Seg(signal: .working, count: 3), Seg(signal: .resting, count: 4)], false),
            ([Seg(signal: .needsYou, count: 1), Seg(signal: .failed, count: 1), Seg(signal: .working, count: 2),
              Seg(signal: .finished, count: 1), Seg(signal: .resting, count: 12)], false),
            ([Seg(signal: .working, count: 3)], false),
            ([], true),
        ]
        let icons = cases.map { StatusItemController.icon(segments: $0.segments, offline: $0.offline) }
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
                icon.draw(in: NSRect(x: 2, y: 20 * (icons.count - 1 - row) + 2, width: Int(icon.size.width), height: 16))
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

    /// Each settings tab, side by side, in settings.png.
    private func renderSettings() {
        let library = PetLibrary(settings: settings)
        library.refresh()
        let images: [NSBitmapImageRep] = SettingsTab.allCases.compactMap { tab in
            let host = NSHostingView(rootView: SettingsView(settings: settings, library: library, tab: tab)
                .environment(\.colorScheme, .dark))
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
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
        let moods: [PetMood] = [.sleeping, .working, .needsYou(count: 3), .failed, .happy, .offline]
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
