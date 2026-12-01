import AppKit
import RexLightsCore
import ServiceManagement
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, lightBar, pet

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return L("General", "通用")
        case .lightBar: return L("Light Bar", "灯条")
        case .pet: return L("Pet", "宠物")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .lightBar: return "light.strip.2"
        case .pet: return "pawprint"
        }
    }
}

struct SettingsView: View {
    @Bindable var settings: AppSettings
    let library: PetLibrary
    @AppStorage("settingsTab") private var storedTab: SettingsTab = .general
    /// Pins a tab (for preview renders); otherwise the last one used.
    private let pinnedTab: SettingsTab?
    @State private var copiedMCP = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    init(settings: AppSettings, library: PetLibrary, tab: SettingsTab? = nil) {
        self.settings = settings
        self.library = library
        self.pinnedTab = tab
    }

    private var tab: SettingsTab { pinnedTab ?? storedTab }

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider()
            Form {
                switch tab {
                case .general: general
                case .lightBar: lightBar
                case .pet: pet
                }
            }
            .formStyle(.grouped)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .id(settings.language)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Tab bar

    /// Icon-over-label tabs, like a classic Preferences toolbar.
    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(SettingsTab.allCases) { item in
                let selected = item == tab
                Button {
                    storedTab = item
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 17, weight: .regular))
                            .frame(height: 20)
                        Text(item.title)
                            .font(.system(size: 11))
                    }
                    .frame(minWidth: 64)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .background(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(selected ? Color.primary.opacity(0.08) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
    }

    // MARK: General

    @ViewBuilder private var general: some View {
        Section(L("Show", "显示")) {
            Toggle(L("Light bar", "灯条"), isOn: $settings.barVisible)
            Toggle(L("Desktop pet", "桌面宠物"), isOn: $settings.petVisible)
            Toggle(L("Captions", "字幕"), isOn: $settings.captionVisible)
            Toggle(L("Idle / seen agents", "显示空闲 / 已看过的 agent"), isOn: $settings.showResting)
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

        Section(L("Sounds", "提示音")) {
            Toggle(L("When an agent needs you", "agent 需要你时"), isOn: $settings.soundWhenNeeded)
            Toggle(L("When an agent finishes", "agent 完成时"), isOn: $settings.soundWhenFinished)
        }

        Section {
            Toggle(L("Show an agent's screen when hovering its light", "悬停灯珠时显示这个 agent 的画面"), isOn: $settings.hoverPreview)
            LabeledContent(L("Hover preview size", "悬停画面大小")) {
                HStack {
                    Slider(value: rounded($settings.previewScale, to: 0.05), in: AppSettings.previewScaleRange)
                    Text("\(Int((settings.previewScale * 100).rounded()))%").monospacedDigit().frame(width: 52, alignment: .trailing)
                }
            }
            .disabled(!settings.hoverPreview)
            Toggle(L("Button on the light bar for every agent's screen", "灯条上显示「所有 agent 的画面」按钮"), isOn: $settings.overviewButton)
            Picker(L("Shortcut for every agent's screen", "打开所有 agent 画面的快捷键"), selection: $settings.overviewShortcut) {
                ForEach(OverviewShortcut.allCases) { Text($0.label).tag($0) }
            }
            if let problem = settings.shortcutProblem {
                Text(problem).font(.caption).foregroundStyle(.red)
            }
            Toggle(L("Answer prompts and reply from previews", "在预览里选确认选项、回复"), isOn: $settings.allowAnswers)
        } header: {
            Text(L("Screen previews", "画面预览"))
        } footer: {
            footer(L(
                "Previews read the terminal's screen once a second while they're open, and keep nothing on disk. They show what's in the terminal, tokens included, so mind screen sharing. Before an option is picked, the screen is read again: if the prompt changed, or the agent is no longer the program in front, nothing is sent. On US keyboards ⌥` is also the accent key (à, è); pick another shortcut if you type those.",
                "预览打开时每秒读一次终端画面，不写磁盘。画面里有什么就显示什么（包括 token），屏幕共享时注意。选选项之前会重新读一次画面：确认框变了，或前台已经不是 agent，就不发送。美式键盘上 ⌥` 也是输入 à、è 的重音键，常打这些字母的话换一个快捷键。"
            ))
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
            Toggle(L("Show pet", "显示宠物"), isOn: $settings.petVisible)
            Picker(L("Pet", "宠物"), selection: $settings.petPack) {
                Text(L("\(PetPackName.builtinName) (built-in)", "\(PetPackName.builtinName)（内置）")).tag("")
                ForEach(library.packs, id: \.self) { Text($0).tag($0) }
                if !settings.petPack.isEmpty, !library.packs.contains(settings.petPack) {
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
        } header: {
            Text(L("Pet", "宠物"))
        }

        Section {
            HStack {
                Button(L("Open Pets Folder", "打开宠物文件夹")) { library.openFolder() }
                Button(copiedMCP ? L("Copied — paste it in Terminal", "已复制，粘到终端运行") : L("Copy MCP Install Command", "复制 MCP 安装命令")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(library.mcpCommand, forType: .string)
                    copiedMCP = true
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

    init(settings: AppSettings, library: PetLibrary) {
        self.settings = settings
        self.library = library
    }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(settings: settings, library: library))
            host.sizingOptions = .preferredContentSize
            let window = TopAnchoredWindow(contentViewController: host)
            window.title = Self.title
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private static var title: String { L("Rex Lights Settings", "Rex Lights 设置") }

    /// Re-titles the window after a language change; its content follows on its own.
    func languageChanged() {
        window?.title = Self.title
    }
}

/// Grows and shrinks from the top edge when the content's height changes
/// (switching tabs), the way Preferences windows do, instead of moving the
/// title bar.
final class TopAnchoredWindow: NSWindow {
    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(topAnchored(frameRect), display: flag)
    }

    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool, animate animateFlag: Bool) {
        super.setFrame(topAnchored(frameRect), display: displayFlag, animate: animateFlag)
    }

    private func topAnchored(_ rect: NSRect) -> NSRect {
        guard isVisible, rect.size != frame.size, rect.origin == frame.origin else { return rect }
        var anchored = rect
        anchored.origin.y = frame.maxY - rect.height
        return anchored
    }
}
