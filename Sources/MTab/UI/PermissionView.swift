import AppKit
import MTabCore
import SwiftUI

final class PermissionWindowController: NSWindowController {
    init(manager: TabGroupManager) {
        let hosting = NSHostingController(rootView: PermissionView(manager: manager))
        let window = NSWindow(contentViewController: hosting)
        window.title = "MTab 权限引导"
        window.styleMask = [.titled, .closable]
        window.setContentSize(NSSize(width: 450, height: 270))
        window.center()
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

struct PermissionView: View {
    @ObservedObject var manager: TabGroupManager

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.stack.badge.plus")
                    .font(.system(size: 32))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text("需要「设备控制和数据访问」权限")
                        .font(.title3.bold())
                    Text("旧版 macOS 称「辅助功能」，用于窗口对齐与快捷键切换")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("请在「系统设置 → 隐私与安全性 → 设备控制和数据访问」中开启 MTab。")
                Text("如已有旧记录仍提示，先点「-」移除再重新添加本应用。")
                Text(Bundle.main.bundlePath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .font(.callout)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))

            Spacer()

            HStack {
                Button("在访达中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
                Button("重新检测") {
                    manager.refreshPermissionAndStartMonitor(promptIfNeeded: true)
                }
                Spacer()
                Button("打开系统设置") {
                    _ = AccessibilityService.isTrusted(prompt: true)
                    AccessibilityService.openAccessibilitySettings()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 450, height: 270)
    }
}
