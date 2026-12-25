import AppKit
import RexLightsCore
import ServiceManagement
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, sounds, lightBar, previews, pet

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return L("General", "通用")
        case .sounds: return L("Sounds", "提示音")
        case .lightBar: return L("Light Bar", "灯条")
        case .previews: return L("Screen Previews", "画面预览")
        case .pet: return L("Pet", "宠物")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .sounds: return "bell.fill"
        case .lightBar: return "light.strip.2"
        case .previews: return "square.grid.2x2.fill"
        case .pet: return "pawprint.fill"
        }
    }

    /// The tile behind the sidebar icon, as in System Settings.
    var tint: Color {
        switch self {
        case .general: return Color(white: 0.55)
        case .sounds: return Color(red: 0.98, green: 0.27, blue: 0.33)
        case .lightBar: return Color(red: 1.0, green: 0.62, blue: 0.04)
        case .previews: return Color(red: 0.04, green: 0.52, blue: 1.0)
        case .pet: return Color(red: 0.69, green: 0.38, blue: 0.95)
        }
    }
}

struct SettingsView: View {
    @Bindable var settings: AppSettings
    let library: PetLibrary
    /// Shows the version and installs updates; nil in preview renders.
    var updater: Updater?
    /// Called with true while the preview size slider is being dragged.
    var onPreviewSizeEditing: (Bool) -> Void = { _ in }
    @AppStorage("settingsTab") private var storedTab: SettingsTab = .general
    /// Pins a tab (for preview renders); otherwise the last one used.
    private let pinnedTab: SettingsTab?
    @State private var copiedMCP: UUID?
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var availableSounds = Sounds.Available()

    init(
        settings: AppSettings, library: PetLibrary, tab: SettingsTab? = nil, updater: Updater? = nil,
        onPreviewSizeEditing: @escaping (Bool) -> Void = { _ in }
    ) {
        self.settings = settings
        self.library = library
        self.updater = updater
        self.pinnedTab = tab
        self.onPreviewSizeEditing = onPreviewSizeEditing
    }

    private var tab: SettingsTab { pinnedTab ?? storedTab }

    static let size = CGSize(width: 700, height: 560)
    static let sidebarWidth: CGFloat = 196
    static let titleBarHeight: CGFloat = 30

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                // In the title bar row, level with the window buttons.
                Text(tab.title)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(height: Self.titleBarHeight)
                    .padding(.horizontal, 20)
                Form {
                    switch tab {
                    case .general: general
                    case .sounds: soundsPane
                    case .lightBar: lightBar
                    case .previews: previews
                    case .pet: pet
                    }
                }
                .formStyle(.grouped)
                // One background under the title and the sections.
                .scrollContentBackground(.hidden)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea(edges: .top)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .id(settings.language)
        .frame(width: Self.size.width, height: Self.size.height)
        .onAppear { launchAtLogin = SMAppService.mainApp.status == .enabled }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            // The settings window is reused, and System Settings can change this while we're away.
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
        .task(id: copiedMCP) {
            guard copiedMCP != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { copiedMCP = nil }
        }
    }

    // MARK: Sidebar

    /// The panes, one row each with a coloured icon tile, like Rex's own
    /// sidebar and System Settings.
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            brand
            ForEach(SettingsTab.allCases) { item in
                let selected = item == tab
                Button {
                    storedTab = item
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(item.tint.gradient))
                        Text(item.title)
                            .font(.system(size: 13))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(selected ? Color.accentColor : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .frame(width: Self.sidebarWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(SidebarMaterial().ignoresSafeArea())
    }

    /// The app's mark, name and version above the panes, lined up with the
    /// rows' icons.
    private var brand: some View {
        HStack(spacing: 10) {
            BrandMark(size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text("Rex Lights")
                    .font(.system(size: 14, weight: .semibold))
                Text(Updater.currentVersion)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 2)
        .padding(.bottom, 12)
        .accessibilityElement(children: .combine)
    }

    // MARK: General

    @ViewBuilder private var general: some View {
        Section(L("Show", "显示")) {
            Toggle(L("Light bar", "灯条"), isOn: $settings.barVisible)
            Toggle(L("Desktop pet", "桌面宠物"), isOn: $settings.petVisible)
            Toggle(L("Idle and seen agents", "空闲 / 已看过的 agent"), isOn: $settings.showResting)
        }

        Section {
            LabeledContent(L("Green light lasts", "绿灯保持")) {
                HStack {
                    Slider(value: rounded($settings.finishedMinutes, to: 1), in: AppSettings.finishedMinutesRange)
                    Text(L("\(Int(settings.finishedMinutes)) min", "\(Int(settings.finishedMinutes)) 分钟"))
                        .monospacedDigit()
                        .frame(width: 60, alignment: .trailing)
                }
            }
        } header: {
            Text(L("Status", "状态"))
        } footer: {
            footer(L(
                "Agents that just finished and you haven't looked at glow green. Switching to their tab, clicking their light, or having them finish in the tab you're looking at all count as seen.",
                "刚完成且没看过的 agent 亮绿灯。切到它的 Tab、点它的灯，或它在你正看着的 Tab 里完成，都算看过。"
            ))
        }

        Section {
            LabeledContent(L("Version", "版本"), value: Updater.currentVersion)
            Toggle(L("Check for updates automatically", "自动检查更新"), isOn: $settings.checkForUpdates)
            if let updater {
                updateRow(updater)
            }
        } header: {
            Text(L("Updates", "更新"))
        }

        Section(L("System", "系统")) {
            Picker(L("Language", "语言"), selection: $settings.language) {
                Text(Lang.systemIsChinese ? L("System (中文)", "跟随系统（中文）") : L("System (English)", "跟随系统（English）"))
                    .tag(LanguageChoice.system)
                Text("English").tag(LanguageChoice.english)
                Text("中文").tag(LanguageChoice.chinese)
            }
            Toggle(L("Open at login", "登录时启动"), isOn: Binding(
                get: { launchAtLogin },
                set: { setLaunchAtLogin($0) }
            ))
            if let loginError {
                Text(loginError).font(.caption).foregroundStyle(.red)
            }
        }
    }

    /// What the updater is doing, and the button that fits.
    @ViewBuilder private func updateRow(_ updater: Updater) -> some View {
        switch updater.state {
        case let .available(release):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("Rex Lights \(release.version) is available", "Rex Lights \(release.version) 可以更新了"))
                        .fontWeight(.semibold)
                    Spacer()
                    Button(L("Install and Relaunch", "安装并重启")) { Task { await updater.install(release) } }
                        .buttonStyle(.borderedProminent)
                }
                let notes = ReleaseNotes.section(release.notes, chinese: Lang.isChinese)
                if !notes.isEmpty {
                    Text(notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(12)
                        .textSelection(.enabled)
                }
            }
        case let .installing(release):
            HStack {
                ProgressView().controlSize(.small)
                Text(L("Downloading and checking \(release.version)…", "正在下载并校验 \(release.version)…"))
            }
        default:
            HStack {
                Text(updateStatus(updater))
                    .foregroundStyle(updater.state.isFailure ? Color.red : Color.secondary)
                    .lineLimit(2)
                Spacer()
                Button(L("Check Now", "立即检查")) { Task { await updater.check() } }
                    .disabled(updater.state == .checking)
            }
        }
    }

    private func updateStatus(_ updater: Updater) -> String {
        switch updater.state {
        case .checking: return L("Checking…", "正在检查…")
        case .upToDate: return L("Up to date", "已经是最新版")
        case let .failed(message): return message
        default:
            guard let checked = updater.lastChecked else { return L("Not checked yet", "还没检查过") }
            return L("Last checked \(checked.formatted(date: .omitted, time: .shortened))",
                     "上次检查 \(checked.formatted(date: .omitted, time: .shortened))")
        }
    }

    // MARK: Sounds

    @ViewBuilder private var soundsPane: some View {
        Section {
            soundRow(L("When an agent needs you", "agent 需要你时"), selection: $settings.neededSound)
            soundRow(L("When an agent fails", "agent 出错时"), selection: $settings.failedSound)
            soundRow(L("When an agent finishes", "agent 完成时"), selection: $settings.finishedSound)
            soundRow(L("When only background work is left", "agent 回完话、只剩后台任务时"), selection: $settings.backgroundSound)
            Toggle(L("Also for Antigravity, by reading its screen", "Antigravity 也提示（需要读它的画面）"), isOn: $settings.readsAntigravity)
                .disabled(settings.backgroundSound.isEmpty)
        } footer: {
            VStack(alignment: .leading, spacing: 10) {
                footer(L(
                    "Picking a sound plays it. Sounds you put in ~/Library/Sounds (.aiff, .wav, .caf, .mp3, .m4a) are listed after the built-in ones. At most one sound every three seconds; when alerts coincide, the first enabled sound wins (needs you, failed, finished, background work left).\n\nOnly background work left: an agent, mostly Claude Code, has replied, but commands, monitors or subagents it started are still running. Its light stays on “working”.\n\nAntigravity doesn’t report that it has replied. When turned on, Rex Lights reads its screen every two seconds, only while it’s working and only in memory, also on the other machines Rex is connected to. Not while the sound above is None.",
                    "选中一个声音会先播放一遍。放进 ~/Library/Sounds 的声音（.aiff、.wav、.caf、.mp3、.m4a）排在系统声音后面。三秒内最多响一次。同时发生时，按「需要你」「出错」「完成」「只剩后台任务」的顺序播放第一个已开启的声音。\n\n只剩后台任务：agent（主要是 Claude Code）已经回完话，但它启动的命令、监视器或子 agent 还在跑。灯仍显示「工作中」。\n\nAntigravity 不会上报自己已经回完话。打开后，Rex Lights 会在它工作期间每两秒读一次它的画面，只在内存里，不写磁盘；Rex 连着的其他机器也一样。上面的声音选「无」时不读。"
                ))
                Button(L("Open Sounds Folder", "打开声音文件夹")) { Sounds.openUserFolder() }
            }
        }
        // Read the folders each time the pane opens, so added files show up.
        .onAppear { availableSounds = Sounds.available() }
    }

    /// A sound picker with "None" first, the built-in sounds, then added
    /// ones, and a button to hear the current one again.
    private func soundRow(_ title: String, selection: Binding<String>) -> some View {
        let current = selection.wrappedValue
        let pick = Binding(
            get: { selection.wrappedValue },
            set: { name in
                selection.wrappedValue = name
                Sounds.preview(name)
            }
        )
        return LabeledContent(title) {
            HStack(spacing: 6) {
                Picker(title, selection: pick) {
                    Text(L("None", "无")).tag("")
                    Divider()
                    ForEach(availableSounds.system, id: \.self) { Text($0).tag($0) }
                    if !availableSounds.added.isEmpty {
                        Divider()
                        ForEach(availableSounds.added, id: \.self) { Text($0).tag($0) }
                    }
                    if !current.isEmpty, !availableSounds.contains(current) {
                        Text(L("\(current) (missing)", "\(current)（找不到）")).tag(current)
                    }
                }
                .labelsHidden()
                .fixedSize()
                Button {
                    Sounds.preview(current)
                } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 16))
                }
                .buttonStyle(.borderless)
                .disabled(current.isEmpty)
                .help(L("Play", "试听"))
                .accessibilityLabel(L("Play \(title)", "试听：\(title)"))
            }
        }
    }

    // MARK: Screen previews

    @ViewBuilder private var previews: some View {
        Section {
            Toggle(L("Show that agent's screen", "显示这个 agent 的画面"), isOn: $settings.hoverPreview)
            LabeledContent(L("Size", "大小")) {
                HStack {
                    // Dragging shows the first light's preview at this size.
                    Slider(value: rounded($settings.previewScale, to: 0.05), in: AppSettings.previewScaleRange) { editing in
                        onPreviewSizeEditing(editing)
                    }
                    Text("\(Int((settings.previewScale * 100).rounded()))%").monospacedDigit().frame(width: 52, alignment: .trailing)
                }
            }
            .disabled(!settings.hoverPreview)
            Toggle(L("Use global 1–9 keys to answer on hover", "悬停时使用全局数字键 1–9 回答"), isOn: $settings.hoverDigitKeys)
                .disabled(!settings.hoverPreview || !settings.allowAnswers)
        } header: {
            Text(L("Hovering a light", "悬停灯珠"))
        } footer: {
            footer(L(
                "Off by default. When enabled, after half a second over a prompt preview, its number keys answer the prompt instead of typing in other apps.",
                "默认关闭。开启后，鼠标停在显示确认框的预览上半秒，对应数字键会选择选项，其他应用将收不到这些按键。"
            ))
        }

        Section {
            Toggle(L("Button on the light bar", "灯条上的按钮"), isOn: $settings.overviewButton)
            ShortcutRow(settings: settings, action: .overview)
        } header: {
            Text(L("Every agent's screen", "所有 agent 的画面"))
        } footer: {
            footer(L(
                "In the overview, the arrow keys pick a screen, Return jumps to it and 1–9 pick that option of its prompt. On US keyboards ⌥` is also the accent key (à, è); pick another shortcut if you type those.",
                "总览里方向键选画面、回车跳过去，1–9 选它确认框里对应的选项。美式键盘上 ⌥` 也是输入 à、è 的重音键，常打这些字母的话换一个快捷键。"
            ))
        }

        Section {
            ShortcutRow(settings: settings, action: .jump)
        } header: {
            Text(L("Go to the agent that needs you", "跳到需要你的 agent"))
        } footer: {
            footer(L(
                "Jumps to an agent waiting on you, or else one that failed or just finished. Press it again for the next one.",
                "跳到等你的 agent；没有的话，跳到出错或刚完成的。再按一次跳到下一个。"
            ))
        }

        Section {
            Toggle(L("Pick options and reply from previews", "在预览里选确认选项、回复"), isOn: $settings.allowAnswers)
        } header: {
            Text(L("Answering", "回答"))
        } footer: {
            footer(L(
                "Previews read the terminal's screen once a second while they're open, and keep nothing on disk. They show what's in the terminal, tokens included, so mind screen sharing. Before an option is picked, the screen is read again: if the prompt changed, or the agent is no longer the program in front, nothing is sent.",
                "预览打开时每秒读一次终端画面，不写磁盘。画面里有什么就显示什么（包括 token），屏幕共享时注意。选选项之前会重新读一次画面：确认框变了，或前台已经不是 agent，就不发送。"
            ))
        }
    }

    // MARK: Light bar

    @ViewBuilder private var lightBar: some View {
        Section {
            LabeledContent(L("Size", "大小")) {
                HStack {
                    Slider(value: rounded($settings.barScale, to: 0.05), in: AppSettings.barScaleRange)
                    Text("\(Int((settings.barScale * 100).rounded()))%").monospacedDigit().frame(width: 52, alignment: .trailing)
                }
            }
        } header: {
            Text(L("Bar", "整体"))
        } footer: {
            footer(L("Scales the whole bar, text included.", "整条灯条一起缩放，包括字幕文字。"))
        }

        Section {
            pointSlider(L("Max width", "最大宽度"), value: $settings.ledMaxLength, in: AppSettings.ledLengthRange)
            pointSlider(L("Min width", "最小宽度"), value: $settings.ledMinLength, in: AppSettings.ledLengthRange)
            pointSlider(L("Height", "高度"), value: $settings.ledHeight, in: AppSettings.ledHeightRange)
            Toggle(L("Separators between sessions", "会话之间加分隔符"), isOn: $settings.separatorsVisible)
        } header: {
            Text(L("Lights", "灯珠"))
        } footer: {
            footer(L(
                "Up to 8 agents get the max width; with more, lights narrow, but never below the min width. Taller lights get a taller bar and wider gaps. Sizes are at 100%.",
                "agent 不超过 8 个时用最大宽度，更多时自动变窄，但不会窄于最小宽度。灯珠越高，灯条和间距也跟着变大。数值按 100% 大小计。"
            ))
        }

        Section {
            Toggle(L("Show captions", "显示字幕"), isOn: $settings.captionVisible)
            LabeledContent(L("Width", "宽度")) {
                HStack {
                    Slider(value: rounded($settings.captionWidth, to: 10), in: AppSettings.captionWidthRange)
                    Text("\(Int(settings.captionWidth)) pt").monospacedDigit().frame(width: 52, alignment: .trailing)
                }
            }
            .disabled(!settings.captionVisible)
        } header: {
            Text(L("Captions", "字幕"))
        } footer: {
            footer(L(
                "Scrolls the most urgent agent's status, title and latest message next to the lights. When agents need you, it only cycles through those.",
                "在灯条右侧滚动显示最要紧 agent 的状态、标题和最新消息；有 agent 等你时只轮播等你的那些。"
            ))
        }
    }

    // MARK: Pet

    @ViewBuilder private var pet: some View {
        Section {
            Picker(L("Pet", "宠物"), selection: $settings.petPack) {
                ForEach(BuiltinPets.all, id: \.id) { pet in
                    Text(L("\(pet.displayName) (built-in)", "\(pet.displayName)（内置）")).tag(pet.id)
                }
                Text(L("\(PetPackName.builtinName) (built-in)", "\(PetPackName.builtinName)（内置）")).tag("")
                if !library.packs.isEmpty { Divider() }
                ForEach(library.packs, id: \.self) { Text($0).tag($0) }
                if case .pack = PetChoice(settings.petPack), !library.packs.contains(settings.petPack) {
                    Text(L("\(settings.petPack) (missing)", "\(settings.petPack)（找不到）")).tag(settings.petPack)
                }
            }
            LabeledContent(L("Size", "大小")) {
                HStack {
                    Slider(value: rounded($settings.petScale, to: 0.05), in: AppSettings.petScaleRange)
                    Text("\(Int((settings.petScale * 100).rounded()))%").monospacedDigit().frame(width: 52, alignment: .trailing)
                }
            }
            if let error = library.error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }

        Section {
            HStack {
                Button(L("Open Pets Folder", "打开宠物文件夹")) { library.openFolder() }
                Button(copiedMCP != nil ? L("Copied — paste it in Terminal", "已复制，粘到终端运行") : L("Copy MCP Install Command", "复制 MCP 安装命令")) {
                    NSPasteboard.general.clearContents()
                    copiedMCP = NSPasteboard.general.setString(library.mcpCommand, forType: .string) ? UUID() : nil
                }
                .help(library.mcpCommand)
            }
        } header: {
            Text(L("Make your own", "自己做"))
        } footer: {
            footer(L(
                "A pet pack is a folder with pet.json and images; edits show up right away. The format is in the folder's README.md. With the MCP server installed, just ask Claude to draw, tweak or switch your pet.",
                "宠物包 = 文件夹里的 pet.json + 图片，改了马上生效，格式见文件夹里的 README.md。装上 MCP 后，可以直接让 Claude 画一只、改一只或换一只。"
            ))
        }
    }

    // MARK: Helpers

    /// Snaps a slider's value without `step:`, which draws a tick per step on macOS.
    private func rounded(_ value: Binding<Double>, to step: Double) -> Binding<Double> {
        Binding(
            get: { value.wrappedValue },
            set: { value.wrappedValue = ($0 / step).rounded() * step }
        )
    }

    private func footer(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pointSlider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: rounded(value, to: 1), in: range)
                Text("\(Int(value.wrappedValue)) pt").monospacedDigit().frame(width: 52, alignment: .trailing)
            }
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = error.localizedDescription + L(
                " Move Rex Lights.app to the Applications folder and try again.",
                "。请把 Rex Lights.app 放到“应用程序”文件夹后再试。"
            )
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let settings: AppSettings
    private let library: PetLibrary
    private let updater: Updater
    /// Forwarded from the preview size slider (see `SettingsView`).
    var onPreviewSizeEditing: (Bool) -> Void = { _ in }

    init(settings: AppSettings, library: PetLibrary, updater: Updater) {
        self.settings = settings
        self.library = library
        self.updater = updater
    }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(
                settings: settings, library: library, updater: updater,
                onPreviewSizeEditing: { [weak self] editing in self?.onPreviewSizeEditing(editing) }
            ))
            host.sizingOptions = .preferredContentSize
            let window = NSWindow(contentViewController: host)
            window.title = Self.title
            Self.style(window)
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private static var title: String { L("Rex Lights Settings", "Rex Lights 设置") }

    /// The sidebar runs up under the title bar, and the pane's title sits in
    /// it, as in Rex and System Settings.
    static func style(_ window: NSWindow) {
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
    }

    /// Re-titles the window after a language change; its content follows on its own.
    func languageChanged() {
        window?.title = Self.title
    }
}

/// The translucent sidebar background of Mac settings windows.
private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
