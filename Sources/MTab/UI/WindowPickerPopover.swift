import AppKit
import MTabCore
import SwiftUI

struct WindowPickerPopover: View {
    @ObservedObject var group: TabGroup
    @ObservedObject var manager: TabGroupManager
    @Binding var isPresented: Bool

    @State private var windows: [DiscoveredWindow] = []
    @State private var searchText: String = ""

    private var filteredWindows: [DiscoveredWindow] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return windows }
        return windows.filter {
            $0.appName.lowercased().contains(query) ||
            $0.title.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("选择窗口并入「\(group.name)」")
                    .font(.headline)
                Spacer()
                Button {
                    refreshWindows()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("刷新窗口列表")
            }

            TextField("搜索应用或窗口标题…", text: $searchText)
                .textFieldStyle(.roundedBorder)

            if !manager.hasAccessibilityPermission {
                VStack(spacing: 6) {
                    Text("需要先在「隐私与安全性 → 设备控制和数据访问」中授权")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("前往系统设置授权") {
                        AccessibilityService.openAccessibilitySettings()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.vertical, 16)
            } else if filteredWindows.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "macwindow")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text(windows.isEmpty ? "没有可添加的独立窗口" : "没有匹配的窗口")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(filteredWindows) { win in
                            Button {
                                manager.addWindow(
                                    cgWindowID: win.cgWindowID,
                                    pid: win.pid,
                                    to: group,
                                    activate: true,
                                    snapToGroupAnchor: false
                                )
                                isPresented = false
                            } label: {
                                HStack(spacing: 8) {
                                    if let icon = win.icon {
                                        Image(nsImage: icon)
                                            .resizable()
                                            .frame(width: 20, height: 20)
                                    } else {
                                        Image(systemName: "macwindow")
                                            .frame(width: 20, height: 20)
                                    }

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(win.title)
                                            .font(.system(size: 12, weight: .medium))
                                            .lineLimit(1)
                                        Text("\(win.appName) · \(Int(win.boundsAX.width))×\(Int(win.boundsAX.height))")
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }

                                    Spacer()

                                    Image(systemName: "plus.circle.fill")
                                        .foregroundStyle(Color.accentColor)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(0.05))
                            )
                        }
                    }
                }
                .frame(maxHeight: 260)
            }
        }
        .padding(12)
        .frame(width: 320)
        .onAppear {
            refreshWindows()
        }
    }

    private func refreshWindows() {
        windows = WindowDiscoveryService.listExternalWindows(
            excludingWindowIDs: Set(group.tabs.map(\.cgWindowID))
        )
    }
}
