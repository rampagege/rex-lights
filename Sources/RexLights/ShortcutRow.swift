import AppKit
import Carbon.HIToolbox
import RexLightsCore
import SwiftUI

struct ShortcutRow: View {
    let settings: AppSettings
    let action: ShortcutAction
    @State private var recording = false
    @State private var error: String?

    private var current: Shortcut { action == .overview ? settings.overviewShortcut : settings.jumpShortcut }
    private var problem: String? { action == .overview ? settings.shortcutProblem : settings.jumpShortcutProblem }

    var body: some View {
        LabeledContent(L("Global shortcut", "全局快捷键")) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(action.presets + [.off], id: \.self) { shortcut in
                        Button {
                            error = settings.choose(shortcut, for: action)
                        } label: {
                            if current.matches(shortcut) {
                                Label(shortcut.label, systemImage: "checkmark")
                            } else {
                                Text(shortcut.label)
                            }
                        }
                    }
                } label: {
                    Text(current.label)
                }
                .fixedSize()
                Button(L("Record…", "录制…")) {
                    error = nil
                    recording = true
                }
                Button(L("Reset", "恢复默认")) {
                    error = settings.choose(action.defaultShortcut, for: action)
                }
                .disabled(current == action.defaultShortcut && problem == nil && error == nil)
            }
        }
        .sheet(isPresented: $recording) {
            ShortcutRecorder(settings: settings, action: action)
        }
        if let message = error ?? problem {
            Text(message).font(.caption).foregroundStyle(.red)
        }
    }
}

/// Listen only to this app's key events while the recording sheet is open.
private struct ShortcutRecorder: View {
    let settings: AppSettings
    let action: ShortcutAction
    @Environment(\.dismiss) private var dismiss
    @State private var monitor: Any?
    @State private var error: String?

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "keyboard").font(.largeTitle)
            Text(action == .overview
                 ? L("Record overview shortcut", "录制总览快捷键")
                 : L("Record jump shortcut", "录制跳转快捷键"))
                .font(.headline)
            Text(L("Hold ⌘, ⌥ or ⌃ and press another key. You can also include ⇧. Press Esc to cancel.",
                   "按住 ⌘、⌥ 或 ⌃，再按一个键。可同时按住 ⇧。按 Esc 取消。"))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let error {
                Text(error).font(.callout).foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(L("Cancel", "取消")) { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(24)
        .frame(width: 360)
        .onAppear {
            guard monitor == nil else { return }
            settings.setRecording(true)
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard let window = NSApp.keyWindow, window.sheetParent != nil,
                      event.window == nil || event.window === window else { return event }
                guard !event.isARepeat else { return nil }
                if event.keyCode == kVK_Escape {
                    dismiss()
                } else if let shortcut = Shortcut(event: event) {
                    error = settings.choose(shortcut, for: action)
                    if error == nil { dismiss() }
                } else {
                    error = L("Include Command, Option or Control.", "组合键需包含 Command、Option 或 Control。")
                }
                return nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            dismiss()
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            settings.setRecording(false)
        }
    }
}
