import AppKit
import RexLightsCore

/// A menu item that runs a closure.
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, state: Bool? = nil, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
        if let state { self.state = state ? .on : .off }
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func run() { handler() }
}

/// Builds the menu used by both the menu bar icon and the bar's right-click.
@MainActor
struct MenuBuilder {
    let monitor: AgentMonitor
    let settings: AppSettings
    let library: PetLibrary
    let resetPositions: () -> Void
    let openSettings: () -> Void
    let openOverview: () -> Void
    let jumpToWaiting: () -> Void
    let updater: Updater

    func make() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        if let release = updater.available {
            menu.addItem(ActionMenuItem(L("Update to \(release.version) and Relaunch…", "更新到 \(release.version) 并重启…")) { [updater] in
                Task { await updater.install(release) }
            })
            menu.addItem(.separator())
        }

        let header = NSMenuItem(title: headerTitle, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        for agent in monitor.agents {
            let signal = monitor.signal(for: agent)
            let item = ActionMenuItem("") { [monitor] in monitor.jump(to: agent) }
            item.attributedTitle = title(for: agent, signal: signal)
            if let msg = agent.msg { item.toolTip = msg }
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let overview = ActionMenuItem(L("All Agents' Screens…", "所有 agent 的画面…"), handler: openOverview)
        if let key = settings.overviewShortcut.menuKey, settings.shortcutProblem == nil {
            // Shown for reference; the shortcut itself is system-wide.
            overview.keyEquivalent = key.key
            overview.keyEquivalentModifierMask = key.modifiers
        }
        menu.addItem(overview)
        let jump = ActionMenuItem(L("Go to the Agent That Needs You", "跳到需要你的 agent"), handler: jumpToWaiting)
        if let key = settings.jumpShortcut.menuKey, settings.jumpShortcutProblem == nil {
            jump.keyEquivalent = key.key
            jump.keyEquivalentModifierMask = key.modifiers
        }
        jump.isEnabled = monitor.agents.contains { [.needsYou, .failed, .finished].contains(monitor.signal(for: $0)) }
        menu.addItem(jump)
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(L("Show Light Bar", "显示灯条"), state: settings.barVisible) { [settings] in
            settings.barVisible.toggle()
        })
        menu.addItem(ActionMenuItem(L("Show Pet", "显示宠物"), state: settings.petVisible) { [settings] in
            settings.petVisible.toggle()
        })
        menu.addItem(petMenu())
        menu.addItem(ActionMenuItem(L("Show Captions", "显示字幕"), state: settings.captionVisible) { [settings] in
            settings.captionVisible.toggle()
        })
        menu.addItem(ActionMenuItem(L("Show Idle / Seen Agents", "显示空闲 / 已看过的 agent"), state: settings.showResting) { [settings] in
            settings.showResting.toggle()
        })
        // Only fresh results (green / red) can be marked; say how many, and
        // grey the item out when there's nothing to do.
        let unseen = monitor.count(.finished) + monitor.count(.failed)
        let markAll = ActionMenuItem(
            unseen > 0 ? L("Mark All as Seen (\(unseen))", "全部标为已看（\(unseen)）") : L("Mark All as Seen", "全部标为已看"),
            handler: { [monitor] in monitor.acknowledgeAll() }
        )
        markAll.isEnabled = unseen > 0
        menu.addItem(markAll)
        menu.addItem(ActionMenuItem(L("Reset Bar and Pet Positions", "灯条和宠物回到默认位置"), handler: resetPositions))
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(L("Check for Updates…", "检查更新…")) { [updater, openSettings] in
            // Settings → General shows what the check finds.
            UserDefaults.standard.set(SettingsTab.general.rawValue, forKey: "settingsTab")
            openSettings()
            Task { await updater.check() }
        })
        menu.addItem(ActionMenuItem(L("Settings…", "设置…"), key: ",", handler: openSettings))
        menu.addItem(ActionMenuItem(L("Quit Rex Lights", "退出 Rex Lights"), key: "q") { NSApp.terminate(nil) })
        return menu
    }

    private func petMenu() -> NSMenuItem {
        let item = NSMenuItem(title: L("Pet", "换宠物"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let builtins = BuiltinPets.all.map { ($0.id, L("\($0.displayName) (built-in)", "\($0.displayName)（内置）")) }
        let choices = builtins + [("", L("\(PetPackName.builtinName) (built-in)", "\(PetPackName.builtinName)（内置）"))]
            + library.packs.map { ($0, $0) }
        for (pack, title) in choices {
            submenu.addItem(ActionMenuItem(title, state: settings.petPack == pack) { [settings] in
                settings.petPack = pack
                settings.petVisible = true
            })
        }
        submenu.addItem(.separator())
        submenu.addItem(ActionMenuItem(L("Open Pets Folder…", "打开宠物文件夹…"), handler: { [library] in library.openFolder() }))
        item.submenu = submenu
        return item
    }

    private var headerTitle: String {
        switch monitor.connection {
        case .missingCLI: return L("rex command not found", "找不到 rex 命令")
        case .offline: return L("Rex server not connected", "Rex server 未连接")
        case .starting: return L("Connecting to Rex…", "正在连接 Rex…")
        case .connected:
            let n = monitor.agents.count
            if n == 0 { return L("No agents", "没有 agent") }
            return L(n == 1 ? "1 agent" : "\(n) agents", "\(n) 个 agent")
        }
    }

    private func title(for agent: Agent, signal: Signal) -> NSAttributedString {
        let text = NSMutableAttributedString(
            string: "● ",
            attributes: [.foregroundColor: Palette.menuBarColor(signal, state: agent.state)]
        )
        text.append(NSAttributedString(string: agent.title))
        text.append(NSAttributedString(
            string: "  \(agent.sessionName) · \(Palette.label(for: agent, signal: signal))",
            attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.menuFont(ofSize: 11)]
        ))
        return text
    }
}

/// The menu bar icon: a tiny version of the light bar.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let monitor: AgentMonitor
    private let menuBuilder: () -> NSMenu
    /// The version a waiting update would bring, if any.
    private let availableUpdate: () -> String?

    init(monitor: AgentMonitor, menuBuilder: @escaping () -> NSMenu, availableUpdate: @escaping () -> String?) {
        self.monitor = monitor
        self.menuBuilder = menuBuilder
        self.availableUpdate = availableUpdate
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        update()
    }

    func update() {
        let offline: Bool
        switch monitor.connection {
        case .offline, .missingCLI: offline = true
        default: offline = false
        }
        var counts: [Signal: Int] = [:]
        for signal in [Signal.needsYou, .failed, .working, .finished, .resting] {
            counts[signal] = monitor.count(signal)
        }
        let segments = MenuBarSummary.segments(counts: counts, showIdle: monitor.settings.showResting)
        let update = availableUpdate()
        item.button?.image = Self.icon(segments: segments, offline: offline, updateAvailable: update != nil)
        item.button?.toolTip = summary(offline: offline)
            + (update.map { L("\nRex Lights \($0) is available", "\nRex Lights \($0) 可以更新了") } ?? "")
    }

    /// "2 need you · 3 working", for the icon's tooltip.
    private func summary(offline: Bool) -> String {
        if offline { return L("Rex Lights — Rex not connected", "Rex Lights — Rex 未连接") }
        let parts: [(Signal, String, String)] = [
            (.needsYou, "need you", "个等你"),
            (.failed, "failed", "个出错"),
            (.working, "working", "个工作中"),
            (.finished, "just finished", "个刚完成"),
            (.resting, "idle", "个闲置"),
        ]
        let counts = parts.compactMap { signal, english, chinese -> String? in
            let n = monitor.count(signal)
            return n > 0 ? L("\(n) \(english)", "\(n) \(chinese)") : nil
        }
        return "Rex Lights — " + (counts.isEmpty ? L("All quiet", "都歇着呢") : counts.joined(separator: " · "))
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let fresh = menuBuilder()
        menu.removeAllItems()
        for entry in fresh.items {
            fresh.removeItem(entry)
            menu.addItem(entry)
        }
    }

    /// The menu bar icon is a count, not a list — the bar already shows each
    /// agent: one colored pill per state with its number on it (waiting,
    /// failed, running, just finished, idle), only for states that have any.
    /// Offline is a red-rimmed "?". A waiting update adds a small dot at the
    /// top right, the usual "something new" mark, much smaller than a pill.
    static func icon(segments: [MenuBarSummary.Segment], offline: Bool, updateAvailable: Bool = false) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold)
        // Whole points throughout: on a 1× display a half-point edge blurs and
        // makes pills look different sizes. One digit makes a 14 × 14 circle.
        let pillHeight: CGFloat = 14, textPad: CGFloat = 3.5, gap: CGFloat = 3
        let items: [(text: String, signal: Signal?)] = offline
            ? [("?", nil)]
            : (segments.isEmpty ? [("0", .resting)] : segments.map { ("\($0.count)", $0.signal) })
        let widths = items.map { item in
            max(pillHeight, ceil((item.text as NSString).size(withAttributes: [.font: font]).width) + textPad * 2)
        }
        let pillsWidth = widths.reduce(0, +) + gap * CGFloat(items.count - 1)
        let dot: CGFloat = 6, dotGap: CGFloat = 1
        let size = NSSize(width: pillsWidth + (updateAvailable ? dotGap + dot : 0), height: 16)

        // Colors resolve inside the handler, against the menu bar's appearance.
        let image = NSImage(size: size, flipped: false) { _ in
            var x: CGFloat = 0
            for (item, width) in zip(items, widths) {
                let rect = NSRect(x: x, y: (16 - pillHeight) / 2, width: width, height: pillHeight)
                let (fill, ink) = pillColors(item.signal)
                if offline {
                    let rim = NSBezierPath(roundedRect: rect.insetBy(dx: 0.6, dy: 0.6), xRadius: pillHeight / 2 - 0.6, yRadius: pillHeight / 2 - 0.6)
                    fill.setFill()
                    rim.fill()
                    rim.lineWidth = 1.2
                    NSColor.systemRed.setStroke()
                    rim.stroke()
                } else {
                    fill.setFill()
                    NSBezierPath(roundedRect: rect, xRadius: pillHeight / 2, yRadius: pillHeight / 2).fill()
                }
                let text = NSAttributedString(string: item.text, attributes: [.font: font, .foregroundColor: ink])
                let textWidth = text.size().width
                // Center the digits' cap height on the pill.
                let baseline = rect.midY - font.capHeight / 2
                text.draw(at: NSPoint(x: rect.midX - textWidth / 2, y: baseline + font.descender))
                x += width + gap
            }
            if updateAvailable {
                // The menu bar's own text color: reads on any menu bar, and
                // isn't one of the state colors.
                NSColor.labelColor.setFill()
                NSBezierPath(ovalIn: NSRect(x: pillsWidth + dotGap, y: 16 - dot - 1, width: dot, height: dot)).fill()
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    /// Fill and text color for a pill; dark text on the light colors. All
    /// fills are solid, so every pill's edge reads the same on any menu bar.
    private static func pillColors(_ signal: Signal?) -> (fill: NSColor, ink: NSColor) {
        let dark = NSColor(white: 0.08, alpha: 0.9)
        switch signal {
        case .needsYou?: return (Palette.nsColor(.needsYou), dark)
        case .finished?: return (Palette.nsColor(.finished), dark)
        case .working?: return (Palette.nsColor(.working), .white)
        case .failed?: return (Palette.nsColor(.failed), .white)
        case .resting?, nil: return (.systemGray, .white)
        }
    }
}
