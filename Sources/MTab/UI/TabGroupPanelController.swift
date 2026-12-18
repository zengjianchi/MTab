import AppKit
import CoreGraphics
import MTabCore
import SwiftUI

final class NonActivatingTabPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class TabGroupPanelController: NSObject, NSWindowDelegate {
    let group: TabGroup
    private weak var manager: TabGroupManager?

    private let panel: NonActivatingTabPanel
    private let backdropPanel: NSPanel
    private var isProgrammaticMove = false
    private var isDraggingPanel = false
    private var isDisposed = false
    private var dragStartPanelOrigin: NSPoint?
    private var dragStartAnchorAX: CGPoint?

    var isActivelyDragging: Bool { isDraggingPanel }

    init(group: TabGroup, manager: TabGroupManager) {
        self.group = group
        self.manager = manager

        let initialFrame = ScreenGeometry.tabBarCocoaFrame(
            windowAnchorAX: group.windowAnchorAX,
            activeWindowWidth: group.activeTab?.size.width,
            isEmpty: group.tabs.isEmpty
        )

        self.panel = NonActivatingTabPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false

        self.backdropPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        backdropPanel.isOpaque = false
        backdropPanel.backgroundColor = .clear
        backdropPanel.hasShadow = true
        backdropPanel.ignoresMouseEvents = true
        backdropPanel.hidesOnDeactivate = false
        backdropPanel.collectionBehavior = [.transient, .ignoresCycle]

        let backdropEffect = NSVisualEffectView()
        backdropEffect.material = .windowBackground
        backdropEffect.blendingMode = .behindWindow
        backdropEffect.state = .active
        backdropEffect.wantsLayer = true
        backdropEffect.layer?.cornerRadius = 11
        backdropEffect.layer?.masksToBounds = true
        backdropEffect.layer?.borderWidth = 1
        backdropEffect.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.18).cgColor
        backdropPanel.contentView = backdropEffect

        super.init()

        panel.delegate = self

        let rootView = TabBarView(
            group: group,
            manager: manager,
            onDragSession: { [weak self] phase in
                self?.handleDragSession(phase)
            },
            onDoubleClickBar: { [weak self] in
                guard let self else { return }
                self.manager?.toggleMaximizeGroup(self.group)
            }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hostingView
    }

    func handleDragSession(_ phase: PanelDragPhase) {
        guard !isDisposed else { return }
        switch phase {
        case .began:
            isDraggingPanel = true
            dragStartPanelOrigin = panel.frame.origin
            dragStartAnchorAX = group.windowAnchorAX

        case .changed(let deltaCocoa):
            applySynchronizedDrag(deltaCocoa: deltaCocoa, finished: false)

        case .ended(let deltaCocoa):
            applySynchronizedDrag(deltaCocoa: deltaCocoa, finished: true)
            isDraggingPanel = false
            dragStartPanelOrigin = nil
            dragStartAnchorAX = nil

            let finalAnchor = group.windowAnchorAX
            manager?.handleTabBarDragged(group: group, newAnchorAX: finalAnchor, moveAllWindows: true)
            syncLayout(elevateToFloating: group.isPinnedOnTop, reorderAboveActive: true)

            if !group.tabs.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                    guard let self, !self.isDisposed, !self.isDraggingPanel,
                          let active = self.group.activeTab,
                          let settledBounds = WindowDiscoveryService.cgBounds(for: active.cgWindowID) else { return }
                    self.group.windowAnchorAX = settledBounds.origin
                    active.size = settledBounds.size
                    self.syncLayout(elevateToFloating: self.group.isPinnedOnTop, reorderAboveActive: true)
                }
            }
        }
    }

    private func applySynchronizedDrag(deltaCocoa: CGSize?, finished: Bool) {
        if group.tabs.isEmpty {
            guard let deltaCocoa, let startPanel = dragStartPanelOrigin else { return }
            let newPanelOrigin = NSPoint(x: startPanel.x + deltaCocoa.width, y: startPanel.y + deltaCocoa.height)
            isProgrammaticMove = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            panel.setFrameOrigin(newPanelOrigin)
            CATransaction.commit()
            isProgrammaticMove = false
            group.windowAnchorAX = ScreenGeometry.windowAnchorAX(fromTabBarCocoaFrame: panel.frame)
            return
        }

        guard let startAnchor = dragStartAnchorAX else { return }
        if let deltaCocoa {
            // Cocoa Y grows up while AX Y grows down.
            let targetAnchorAX = CGPoint(
                x: startAnchor.x + deltaCocoa.width,
                y: startAnchor.y - deltaCocoa.height
            )
            manager?.handleTabBarDragged(group: group, newAnchorAX: targetAnchorAX, moveAllWindows: finished)
        }

        // Snap MTab's top bar and outer wrapper to the external window's actual WindowServer bounds
        // so they NEVER pull ahead of or split from the wrapped app window.
        guard let active = group.activeTab,
              let actualBounds = WindowDiscoveryService.cgBounds(for: active.cgWindowID) else {
            return
        }
        group.windowAnchorAX = actualBounds.origin

        let barCocoa = ScreenGeometry.tabBarCocoaFrame(
            windowAnchorAX: actualBounds.origin,
            activeWindowWidth: actualBounds.width,
            isEmpty: false
        )
        let bodySize = (group.backdropMode == .backdrop) ? group.maxTabSize : actualBounds.size
        let containerCocoa = ScreenGeometry.containerCocoaFrame(
            windowAnchorAX: actualBounds.origin,
            bodySize: bodySize
        )

        isProgrammaticMove = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.setFrameOrigin(barCocoa.origin)
        backdropPanel.setFrameOrigin(containerCocoa.origin)
        CATransaction.commit()
        isProgrammaticMove = false
    }

    func show() {
        panel.orderFront(nil)
    }

    func bringToFrontNormal() {
        if panel.isMiniaturized {
            panel.deminiaturize(nil)
        }
        panel.level = group.isPinnedOnTop ? .floating : .normal
        panel.orderFrontRegardless()
    }

    func miniaturize() {
        backdropPanel.orderOut(nil)
        panel.miniaturize(nil)
    }

    func fadeOutForActiveMinimize() {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.14
            panel.animator().alphaValue = 0
            backdropPanel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.group.isMinimized else {
                    self?.panel.alphaValue = 1
                    self?.backdropPanel.alphaValue = 1
                    return
                }
                self.panel.orderOut(nil)
                self.backdropPanel.orderOut(nil)
                self.panel.alphaValue = 1
                self.backdropPanel.alphaValue = 1
            }
        })
    }

    func deminiaturize() {
        if panel.isMiniaturized {
            panel.deminiaturize(nil)
        }
        panel.alphaValue = 1
        backdropPanel.alphaValue = 1
        syncLayout(elevateToFloating: group.isPinnedOnTop, reorderAboveActive: true)
    }

    func closeAll() {
        isDisposed = true
        panel.delegate = nil
        panel.orderOut(nil)
        panel.close()
        backdropPanel.orderOut(nil)
        backdropPanel.close()
    }

    func dropZoneCocoaRect() -> NSRect? {
        guard !panel.isMiniaturized, panel.isVisible else { return nil }
        let frame = panel.frame
        if group.tabs.isEmpty {
            return frame.insetBy(dx: -16, dy: -16)
        }
        // Extend around the Tab Bar so dragging a window's title bar
        // up to the bar reliably highlights and captures it.
        return NSRect(
            x: frame.minX - 16,
            y: frame.minY - 48,
            width: frame.width + 32,
            height: frame.height + 68
        )
    }

    func syncLayout(elevateToFloating: Bool, reorderAboveActive: Bool) {
        guard !isDisposed, !isDraggingPanel, !panel.isMiniaturized, !group.isMinimized else { return }

        let targetFrame = ScreenGeometry.tabBarCocoaFrame(
            windowAnchorAX: group.windowAnchorAX,
            activeWindowWidth: group.activeTab?.size.width,
            isEmpty: group.tabs.isEmpty
        )

        isProgrammaticMove = true
        if abs(panel.frame.origin.x - targetFrame.origin.x) > 0.5 ||
            abs(panel.frame.origin.y - targetFrame.origin.y) > 0.5 ||
            abs(panel.frame.width - targetFrame.width) > 0.5 ||
            abs(panel.frame.height - targetFrame.height) > 0.5 {
            panel.setFrame(targetFrame, display: true)
        }
        isProgrammaticMove = false

        panel.hasShadow = group.tabs.isEmpty
        let desiredBehavior: NSWindow.CollectionBehavior = group.tabs.isEmpty ? [] : [.transient, .ignoresCycle]
        if panel.collectionBehavior != desiredBehavior {
            panel.collectionBehavior = desiredBehavior
        }

        // Always position the outer backdrop below the active window FIRST,
        // then position the Tab Bar panel above the active window so the Tab Bar
        // can NEVER get buried behind the backdrop.
        syncBackdropFrameOnly()

        if elevateToFloating {
            panel.level = .floating
            panel.orderFrontRegardless()
        } else {
            panel.level = .normal
            if let activeWID = group.activeTab?.cgWindowID {
                panel.order(.above, relativeTo: Int(activeWID))
            } else if reorderAboveActive {
                panel.orderFrontRegardless()
            }
        }
    }

    func syncBackdropFrameOnly() {
        guard !isDisposed, !panel.isMiniaturized, !group.isMinimized else { return }

        guard !group.tabs.isEmpty,
              let active = group.activeTab else {
            backdropPanel.orderOut(nil)
            return
        }

        let bodySize = (group.backdropMode == .backdrop) ? group.maxTabSize : active.size
        let cocoaRect = ScreenGeometry.containerCocoaFrame(
            windowAnchorAX: group.windowAnchorAX,
            bodySize: bodySize
        )

        if abs(backdropPanel.frame.origin.x - cocoaRect.origin.x) > 0.5 ||
            abs(backdropPanel.frame.origin.y - cocoaRect.origin.y) > 0.5 ||
            abs(backdropPanel.frame.width - cocoaRect.width) > 0.5 ||
            abs(backdropPanel.frame.height - cocoaRect.height) > 0.5 {
            backdropPanel.setFrame(cocoaRect, display: true)
        }
        backdropPanel.level = .normal
        backdropPanel.order(.below, relativeTo: Int(active.cgWindowID))
    }

    // MARK: - NSWindowDelegate

    func windowDidMove(_ notification: Notification) {
        guard !isProgrammaticMove, !isDisposed else { return }
        let newAnchor = ScreenGeometry.windowAnchorAX(fromTabBarCocoaFrame: panel.frame)
        manager?.handleTabBarDragged(group: group, newAnchorAX: newAnchor, moveAllWindows: !isDraggingPanel)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        guard !isDisposed else { return }
        manager?.restoreGroup(id: group.id)
    }
}
