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

        monitor.visibleAgents.forEach { menu.addItem(agentItem($0)) }
        if !settings.showResting {
            // Out of the way, but still one step from a jump.
            let resting = monitor.agents.filter { monitor.signal(for: $0) == .resting }
            if !resting.isEmpty { menu.addItem(restingMenu(resting)) }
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
        let unseen = monitor.agents.count { monitor.signal(for: $0).isUnseenResult }
        let markAll = ActionMenuItem(
            unseen > 0 ? L("Mark All as Seen (\(unseen))", "全部标为已看（\(unseen)）") : L("Mark All as Seen", "全部标为已看"),
            handler: { [monitor] in monitor.acknowledgeAll() }
        )
        markAll.isEnabled = unseen > 0
        menu.addItem(markAll)
        menu.addItem(ActionMenuItem(L("Reset Bar and Pet Positions", "灯条和宠物回到默认位置"), handler: resetPositions))
        menu.addItem(.separator())
        let check = ActionMenuItem(L("Check for Updates…", "检查更新…")) { [updater, openSettings] in
            // Settings → General shows what the check finds.
            UserDefaults.standard.set(SettingsTab.general.rawValue, forKey: "settingsTab")
            openSettings()
            Task { await updater.check() }
        }
        check.isEnabled = !updater.isInstalling
        menu.addItem(check)
        menu.addItem(ActionMenuItem(L("Settings…", "设置…"), key: ",", handler: openSettings))
        menu.addItem(ActionMenuItem(L("Quit Rex Lights", "退出 Rex Lights"), key: "q") { NSApp.terminate(nil) })
        return menu
    }

    private func agentItem(_ agent: Agent) -> NSMenuItem {
        let item = ActionMenuItem("") { [monitor] in monitor.jump(to: agent) }
        item.attributedTitle = title(for: agent, signal: monitor.signal(for: agent))
        if let msg = agent.msg { item.toolTip = msg }
        return item
    }

    private func restingMenu(_ agents: [Agent]) -> NSMenuItem {
        let n = agents.count
        let title = monitor.agents.count == n
            ? L("\(n) idle / seen", "\(n) 个空闲 / 已看过")
            : L("\(n) more idle / seen", "另有 \(n) 个空闲 / 已看过")
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        agents.forEach { submenu.addItem(agentItem($0)) }
        item.submenu = submenu
        return item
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
        let update = availableUpdate()
        item.button?.image = Self.icon(MenuBarSummary.icon(counts: counts), offline: offline, updateAvailable: update != nil)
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

    /// The menu bar icon, drawn like the icons around it: a small outlined
    /// bar with three lights, in the menu bar's own text color. The lights
    /// are lit while any agent works or waits and dim when all are idle.
    /// Only the most urgent state that wants you gets color: a badge on the
    /// bar's corner, with its count beside the bar (the bar itself already
    /// shows each agent). Offline, the bar is dimmed and struck through. A
    /// waiting update, with no other badge, is a badge in the text color.
    static func icon(_ summary: MenuBarSummary.Icon, offline: Bool, updateAvailable: Bool = false) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        let bar = NSSize(width: 23, height: 12)
        // Room above the bar for the badge, which sticks out of its corner.
        let height: CGFloat = 18
        let badge = offline ? nil : summary.badge
        let number = badge != nil && summary.count > 0 ? "\(summary.count)" : nil
        let numberWidth = number.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) } ?? 0
        let size = NSSize(width: bar.width + 2 + (number == nil ? 0 : 3 + numberWidth), height: height)

        // Colors resolve inside the handler, against the menu bar's appearance.
        let image = NSImage(size: size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let ink = NSColor.labelColor
            let body = NSRect(x: 0, y: (height - bar.height) / 2, width: bar.width, height: bar.height)
            // In a layer of its own, so cutting around the badge and the
            // strike leaves the menu bar behind alone.
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            let rim = body.insetBy(dx: 0.75, dy: 0.75)
            let outline = NSBezierPath(roundedRect: rim, xRadius: rim.height / 2, yRadius: rim.height / 2)
            outline.lineWidth = 1.5
            (offline ? ink.withAlphaComponent(0.4) : ink).setStroke()
            outline.stroke()
            let light = NSSize(width: 5, height: 3), gap: CGFloat = 1.5
            (summary.lit && !offline ? ink : ink.withAlphaComponent(0.3)).setFill()
            var x = body.minX + (body.width - light.width * 3 - gap * 2) / 2
            for _ in 0..<3 {
                let rect = NSRect(x: x, y: body.midY - light.height / 2, width: light.width, height: light.height)
                NSBezierPath(roundedRect: rect, xRadius: light.height / 2, yRadius: light.height / 2).fill()
                x += light.width + gap
            }
            let dotColor = badge.map { Palette.nsColor($0) } ?? (updateAvailable && !offline ? ink : nil)
            if let dotColor {
                let dot = NSRect(x: bar.width - 6, y: 0, width: 8, height: 8)
                context.setBlendMode(.clear)
                NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
                context.setBlendMode(.normal)
                dotColor.setFill()
                NSBezierPath(ovalIn: dot).fill()
            }
            if offline {
                let from = NSPoint(x: 3, y: 1.5), to = NSPoint(x: bar.width - 3, y: height - 1.5)
                let cut = NSBezierPath()
                cut.move(to: from)
                cut.line(to: to)
                cut.lineWidth = 4.5
                context.setBlendMode(.clear)
                cut.stroke()
                context.setBlendMode(.normal)
                let strike = NSBezierPath()
                strike.move(to: from)
                strike.line(to: to)
                strike.lineWidth = 1.5
                strike.lineCapStyle = .round
                ink.setStroke()
                strike.stroke()
            }
            context.endTransparencyLayer()
            if let number {
                // The digits' cap height centered on the bar. Without
                // .usesLineFragmentOrigin, the rect's origin is the baseline.
                let baseline = (body.midY + font.capHeight / 2).rounded()
                NSAttributedString(string: number, attributes: [.font: font, .foregroundColor: ink])
                    .draw(with: NSRect(x: bar.width + 5, y: baseline, width: numberWidth + 2, height: 0), options: [])
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}
