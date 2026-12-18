import AppKit
import MTabCore
import SwiftUI

final class PermissionWindowController: NSWindowController {
    init(manager: TabGroupManager) {
        let hosting = NSHostingController(rootView: PermissionView(manager: manager))
        let window = NSWindow(contentViewController: hosting)
        window.title = "MTab 权限引导"
        window.styleMask = [.titled, .closable]
        window.setContentSize(NSSize(width: 470, height: 325))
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
                    .font(.system(size: 34))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text("需要「设备控制和数据访问」权限")
                        .font(.title3.bold())
                    Text("（旧版 macOS 称为「辅助功能」）用于对齐多开窗口、识别拖入和响应 Control + Tab")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Label("请确认在「隐私与安全性 → 设备控制和数据访问」中开启 MTab。", systemImage: "checkmark.shield")
                Label("若列表里已有旧 MTab 仍弹窗：先点「-」删掉旧记录，再点「+」重新添加本应用。", systemImage: "arrow.triangle.2.circlepath")
                Text("当前运行路径：\(Bundle.main.bundlePath)")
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
                Button("检测权限状态") {
                    manager.refreshPermissionAndStartMonitor(promptIfNeeded: true)
                }
                Spacer()
                Button("打开系统设置授权") {
                    _ = AccessibilityService.isTrusted(prompt: true)
                    AccessibilityService.openAccessibilitySettings()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 470, height: 325)
    }
}
