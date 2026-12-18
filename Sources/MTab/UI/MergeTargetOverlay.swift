import AppKit
import MTabCore
import SwiftUI

@MainActor
final class MergeTargetOverlayController {
    private let panel: NSPanel
    private var currentText: String = ""

    init() {
        self.panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
    }

    func show(aroundAXRect axRect: CGRect, message: String) {
        let cocoaRect = ScreenGeometry.cocoaRect(fromAXRect: axRect.insetBy(dx: -4, dy: -4))
        if abs(panel.frame.origin.x - cocoaRect.origin.x) > 0.5 ||
            abs(panel.frame.origin.y - cocoaRect.origin.y) > 0.5 ||
            abs(panel.frame.width - cocoaRect.width) > 0.5 ||
            abs(panel.frame.height - cocoaRect.height) > 0.5 ||
            currentText != message {
            currentText = message
            let hosting = NSHostingView(rootView: MergeTargetOverlayView(message: message))
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            panel.contentView = hosting
            panel.setFrame(cocoaRect, display: true)
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
    }
}

private struct MergeTargetOverlayView: View {
    let message: String

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.accentColor.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2.5)
                )

            HStack(spacing: 6) {
                Image(systemName: "rectangle.stack.badge.plus")
                Text(message)
                    .font(.system(size: 12, weight: .semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.accentColor))
            .foregroundStyle(.white)
            .shadow(radius: 4)
            .padding(.top, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
