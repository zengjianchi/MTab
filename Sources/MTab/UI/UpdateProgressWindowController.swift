import AppKit
import SwiftUI

@MainActor
final class UpdateProgressState: ObservableObject {
    @Published var statusText: String = "正在连接更新服务器…"
    @Published var progress: Double?
    @Published var detailText: String = ""
    @Published var canCancel: Bool = true
}

@MainActor
final class UpdateProgressWindowController: NSWindowController {
    let state = UpdateProgressState()
    var onCancel: (() -> Void)?

    init(version: String) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 146),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.title = "正在更新 MTab v\(version)"
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)

        let rootView = UpdateProgressView(state: state) { [weak self] in
            self?.onCancel?()
        }
        window.contentViewController = NSHostingController(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private struct UpdateProgressView: View {
    @ObservedObject var state: UpdateProgressState
    var onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(state.statusText)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)

            if let progress = state.progress {
                ProgressView(value: progress, total: 1)
                    .progressViewStyle(.linear)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
            }

            HStack {
                Text(state.detailText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Button("取消") {
                    onCancel()
                }
                .disabled(!state.canCancel)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}
