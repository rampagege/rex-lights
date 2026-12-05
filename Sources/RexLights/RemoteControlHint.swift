import AppKit
import RexLightsCore
import SwiftUI

/// Pops up next to the pointer when Rex refused to switch to another
/// session because its Remote Control setting is off. Without it a click on
/// a light, the pet or a card would seem to do nothing.
@MainActor
final class RemoteControlHint {
    private var panel: FloatingPanel?
    private var hideTask: Task<Void, Never>?

    func show(near point: NSPoint = NSEvent.mouseLocation) {
        let host = ClickThroughHostingView(rootView: RemoteControlHintView(
            openSettings: { [weak self] in
                AgentMonitor.openRexSettings()
                self?.hide()
            },
            close: { [weak self] in self?.hide() }
        ))
        let size = host.fittingSize
        let panel = self.panel ?? FloatingPanel(size: size)
        self.panel = panel
        panel.hasShadow = true
        panel.isMovable = false
        panel.contentView = host
        // Below and to the right of the pointer, like a tooltip.
        let frame = NSRect(x: point.x + 8, y: point.y - 16 - size.height, width: size.width, height: size.height)
        panel.setFrame(ScreenFit.clamp(frame, anchor: point), display: true)
        panel.orderFrontRegardless()

        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        panel?.orderOut(nil)
    }
}

/// Buttons in a panel that never becomes key still answer the first click.
private final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct RemoteControlHintView: View {
    let openSettings: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "switch.2")
                .font(.system(size: 18))
                .foregroundStyle(.secondary)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Rex didn't switch to that session", "Rex 没有切到那个会话"))
                    .font(.system(size: 13, weight: .semibold))
                Text(L("Turn on Remote Control in Rex Settings → General, then click again.",
                       "在 Rex 设置 → General 打开 Remote Control，再点一次就能跳过去。"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L("Open Rex Settings", "打开 Rex 设置"), action: openSettings)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .padding(.top, 4)
            }
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Close", "关闭"))
        }
        .padding(12)
        .frame(width: 300, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }
}
