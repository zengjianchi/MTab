import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import Foundation
import MTabCore

@MainActor
public final class TabGroupManager: ObservableObject, GlobalEventMonitorDelegate {
    @Published public var groups: [TabGroup] = []
    @Published public var hasAccessibilityPermission: Bool = false
    @Published public var isDraggingExternalWindow: Bool = false
    @Published public var availableUpdate: ReleaseInfo?
    @Published public var isCheckingUpdate: Bool = false
    @Published public var isInstallingUpdate: Bool = false

    public var lastFocusedGroupID: UUID?

    private var panelControllers: [UUID: TabGroupPanelController] = [:]
    private var observers: [CGWindowID: WindowAXObserver] = [:]
    private var suppressAXSyncUntil: [UUID: Date] = [:]
    private var preZoomFramesByTabID: [UUID: (anchorAX: CGPoint, size: CGSize)] = [:]
    private var recentlyHiddenAtByPID: [pid_t: Date] = [:]
    private var isSwitchingTabUntil: Date = .distantPast
    private var groupNumberCounter: Int = 1

    private let eventMonitor = GlobalEventMonitor()
    private var livenessTimer: Timer?
    private var permissionTimer: Timer?
    private var workspaceObserver: NSObjectProtocol?

    private var permissionWindowController: PermissionWindowController?
    private var updateProgressWindowController: UpdateProgressWindowController?
    private var updateInstallTask: Task<Void, Never>?
    private lazy var mergeOverlay = MergeTargetOverlayController()

    public init() {
        eventMonitor.delegate = self
    }

    public func start() {
        refreshPermissionAndStartMonitor(promptIfNeeded: false)
        observeWorkspaceActivation()
        startTimers()

        if groups.isEmpty {
            _ = createGroup()
        }
    }

    public func shutdown() {
        for group in groups {
            for (idx, tab) in group.tabs.enumerated() {
                unhideIfNeeded(pid: tab.pid)
                if let ax = AccessibilityService.axWindow(for: tab.cgWindowID, pid: tab.pid) ?? tab.axElement {
                    if AccessibilityService.isMinimized(ax) {
                        AccessibilityService.setMinimized(false, of: ax)
                    }
                    if group.isMinimized || group.backdropMode == .cornerHide || tab.id != group.activeTab?.id {
                        let cascade = CGPoint(
                            x: group.windowAnchorAX.x + CGFloat(idx * 24),
                            y: group.windowAnchorAX.y + CGFloat(idx * 24)
                        )
                        AccessibilityService.setPosition(cascade, of: ax)
                    }
                }
            }
        }
        livenessTimer?.invalidate()
        permissionTimer?.invalidate()
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
        }
        eventMonitor.stop()
    }

    // MARK: - Permissions

    public func refreshPermissionAndStartMonitor(promptIfNeeded: Bool) {
        let trusted = AccessibilityService.isTrusted(prompt: promptIfNeeded)
        hasAccessibilityPermission = trusted
        if trusted {
            _ = eventMonitor.start()
            permissionWindowController?.close()
            permissionWindowController = nil
        } else if permissionWindowController == nil {
            showPermissionWindow()
        }
    }

    public func showPermissionWindow() {
        if permissionWindowController == nil {
            permissionWindowController = PermissionWindowController(manager: self)
        }
        permissionWindowController?.showWindow(nil)
        permissionWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    // MARK: - Group Lifecycle

    @discardableResult
    public func createGroup(name: String? = nil) -> TabGroup {
        let index = groupNumberCounter
        groupNumberCounter += 1

        let offset = CGFloat((groups.count % 5) * 36)
        let screenVisible = NSScreen.main?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1200, height: 800)
        let defaultCocoa = NSPoint(
            x: screenVisible.minX + 120 + offset,
            y: screenVisible.maxY - 110 - offset
        )
        let defaultAX = ScreenGeometry.axPoint(fromCocoaPoint: defaultCocoa)

        let group = TabGroup(
            name: name ?? "标签组 \(index)",
            windowAnchorAX: defaultAX
        )
        groups.append(group)
        lastFocusedGroupID = group.id

        let controller = TabGroupPanelController(group: group, manager: self)
        panelControllers[group.id] = controller
        controller.syncLayout(elevateToFloating: group.isPinnedOnTop, reorderAboveActive: false)
        controller.bringToFrontNormal()
        return group
    }

    public func focusGroup(_ group: TabGroup) {
        lastFocusedGroupID = group.id
        if group.isMinimized {
            restoreGroup(id: group.id)
            return
        }
        if let active = group.activeTab {
            activateTab(active, in: group)
        } else {
            panelControllers[group.id]?.bringToFrontNormal()
        }
    }

    public func minimizeGroup(id: UUID) {
        guard let group = groups.first(where: { $0.id == id }) else { return }
        group.isMinimized = true
        isSwitchingTabUntil = Date().addingTimeInterval(0.45)
        suppressAXSyncUntil[group.id] = Date().addingTimeInterval(0.45)

        if group.tabs.isEmpty {
            panelControllers[id]?.miniaturize()
            return
        }

        // Keep inactive tabs parked in the corner (no Dock clutter),
        // and minimize only the active window so macOS plays a natural full-window minimize animation
        // while MTab's chrome fades out cleanly.
        if let active = group.activeTab {
            parkInactiveTabsInCorner(in: group, keeping: active)
            if let activeAX = active.axElement, !AccessibilityService.isMinimized(activeAX) {
                AccessibilityService.setMinimized(true, of: activeAX)
            }
        }
        panelControllers[id]?.fadeOutForActiveMinimize()
    }

    public func restoreGroup(id: UUID) {
        guard let group = groups.first(where: { $0.id == id }) else { return }
        group.isMinimized = false
        panelControllers[id]?.deminiaturize()
        if let active = group.activeTab {
            activateTab(active, in: group)
        } else {
            panelControllers[id]?.bringToFrontNormal()
        }
    }

    public func togglePin(for group: TabGroup) {
        group.isPinnedOnTop.toggle()
        panelControllers[group.id]?.syncLayout(
            elevateToFloating: group.isPinnedOnTop,
            reorderAboveActive: group.id == lastFocusedGroupID
        )
    }

    public func disbandGroup(id: UUID) {
        guard let idx = groups.firstIndex(where: { $0.id == id }) else { return }
        let group = groups[idx]

        for (idx, tab) in group.tabs.enumerated() {
            observers.removeValue(forKey: tab.cgWindowID)
            unhideIfNeeded(pid: tab.pid)
            if let ax = AccessibilityService.axWindow(for: tab.cgWindowID, pid: tab.pid) ?? tab.axElement {
                if AccessibilityService.isMinimized(ax) {
                    AccessibilityService.setMinimized(false, of: ax)
                }
                if group.backdropMode == .cornerHide && tab.id != group.activeTab?.id {
                    let cascade = CGPoint(
                        x: group.windowAnchorAX.x + CGFloat(idx * 24),
                        y: group.windowAnchorAX.y + CGFloat(idx * 24)
                    )
                    AccessibilityService.setPosition(cascade, of: ax)
                }
            }
        }

        panelControllers[id]?.closeAll()
        panelControllers.removeValue(forKey: id)
        groups.remove(at: idx)

        if lastFocusedGroupID == id {
            lastFocusedGroupID = groups.first?.id
        }
    }

    // MARK: - Tab Management

    public var managedWindowIDs: Set<CGWindowID> {
        Set(groups.flatMap { $0.tabs.map(\.cgWindowID) })
    }

    @discardableResult
    public func addWindow(
        cgWindowID: CGWindowID,
        pid: pid_t,
        to group: TabGroup,
        activate: Bool = true,
        snapToGroupAnchor: Bool = true
    ) -> Bool {
        // Remove from any previous group if moving across groups.
        for other in groups where other.id != group.id && other.contains(cgWindowID: cgWindowID) {
            detachTab(cgWindowID: cgWindowID, from: other, restorePositionOffset: false)
        }

        if let existing = group.tabs.first(where: { $0.cgWindowID == cgWindowID }) {
            if activate {
                activateTab(existing, in: group)
            }
            return true
        }

        guard let item = WindowDiscoveryService.makeTabItem(cgWindowID: cgWindowID, pid: pid) else {
            return false
        }

        if group.tabs.isEmpty, !snapToGroupAnchor,
           let ax = item.axElement,
           let currentPos = AccessibilityService.position(of: ax) {
            group.windowAnchorAX = ScreenGeometry.clampedWindowAnchorAX(currentPos, windowWidth: item.size.width)
        } else {
            group.windowAnchorAX = ScreenGeometry.clampedWindowAnchorAX(group.windowAnchorAX, windowWidth: item.size.width)
        }

        group.addTab(item, activate: activate)
        installAXObserver(for: item, in: group)
        refreshDockBadges()

        if activate {
            activateTab(item, in: group)
        } else {
            alignTab(item, to: group.windowAnchorAX, groupID: group.id)
            panelControllers[group.id]?.syncLayout(elevateToFloating: group.isPinnedOnTop, reorderAboveActive: false)
        }
        return true
    }

    public func detachTab(id: UUID, from group: TabGroup) {
        guard let tab = group.tabs.first(where: { $0.id == id }) else { return }
        detachTab(cgWindowID: tab.cgWindowID, from: group, restorePositionOffset: true)
    }

    public func detachTab(cgWindowID: CGWindowID, from group: TabGroup, restorePositionOffset: Bool) {
        observers.removeValue(forKey: cgWindowID)
        guard let removed = group.removeTab(cgWindowID: cgWindowID) else { return }
        preZoomFramesByTabID.removeValue(forKey: removed.id)

        if let ax = removed.axElement {
            unhideIfNeeded(pid: removed.pid)
            if AccessibilityService.isMinimized(ax) {
                AccessibilityService.setMinimized(false, of: ax)
            }
            if restorePositionOffset {
                let offsetAnchor = CGPoint(
                    x: group.windowAnchorAX.x + 28,
                    y: group.windowAnchorAX.y + 28
                )
                AccessibilityService.setPosition(offsetAnchor, of: ax)
                AccessibilityService.focusWindow(ax, pid: removed.pid)
            }
        }

        if let nextActive = group.activeTab {
            activateTab(nextActive, in: group)
        } else {
            panelControllers[group.id]?.syncLayout(elevateToFloating: group.isPinnedOnTop, reorderAboveActive: false)
        }
    }

    public func activateTab(_ tab: TabItem, in group: TabGroup) {
        isSwitchingTabUntil = Date().addingTimeInterval(0.35)
        group.activeTabID = tab.id
        lastFocusedGroupID = group.id

        let wasHidden = unhideIfNeeded(pid: tab.pid)

        guard let ax = AccessibilityService.axWindow(for: tab.cgWindowID, pid: tab.pid) ?? tab.axElement else {
            detachTab(cgWindowID: tab.cgWindowID, from: group, restorePositionOffset: false)
            return
        }

        let wasMinimized = AccessibilityService.isMinimized(ax)
        if wasMinimized {
            AccessibilityService.setMinimized(false, of: ax)
        }

        if let latestSize = AccessibilityService.size(of: ax) {
            tab.size = latestSize
        }
        if let latestTitle = AccessibilityService.title(of: ax), !latestTitle.isEmpty {
            tab.title = latestTitle
        }

        // Align active window to group anchor while keeping its original size intact.
        alignTab(tab, to: group.windowAnchorAX, groupID: group.id)

        // Bring the target window & app to front first so focus never drops to a third app.
        AccessibilityService.raiseAndActivate(ax, pid: tab.pid)
        syncAllPanelZOrders(focusedGroupID: group.id)

        // Hide inactive tabs without animation according to the group's mode.
        if group.backdropMode == .cornerHide {
            parkInactiveTabsInCorner(in: group, keeping: tab)
        } else if group.backdropMode == .minimizeInactive {
            hideInactiveTabs(in: group, keeping: tab)
        }

        // If the window was just unminimized or unhidden, re-align and re-raise after transition.
        if wasMinimized || wasHidden {
            let groupID = group.id
            let targetPID = tab.pid
            let delay: TimeInterval = wasMinimized ? 0.14 : 0.05
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self,
                      let currentGroup = self.groups.first(where: { $0.id == groupID }),
                      currentGroup.activeTab?.id == tab.id else { return }
                let freshAX = AccessibilityService.axWindow(for: tab.cgWindowID, pid: targetPID) ?? ax
                self.alignTab(tab, to: currentGroup.windowAnchorAX, groupID: groupID)
                AccessibilityService.raiseAndActivate(freshAX, pid: targetPID)
                self.syncAllPanelZOrders(focusedGroupID: groupID)
            }
        }
    }

    private func parkInactiveTabsInCorner(in group: TabGroup, keeping activeTab: TabItem) {
        suppressAXSyncUntil[group.id] = Date().addingTimeInterval(0.35)

        for other in group.tabs where other.id != activeTab.id {
            unhideIfNeeded(pid: other.pid)
            guard let otherAX = other.axElement else { continue }
            if AccessibilityService.isMinimized(otherAX) {
                AccessibilityService.setMinimized(false, of: otherAX)
            }
            let targetPark = ScreenGeometry.cornerParkPointAX(
                forWindowSize: other.size,
                nearAnchorAX: group.windowAnchorAX
            )
            let currentPos = AccessibilityService.position(of: otherAX)
            if currentPos == nil || hypot(currentPos!.x - targetPark.x, currentPos!.y - targetPark.y) > 8 {
                AccessibilityService.setPosition(targetPark, of: otherAX)
            }
        }
    }

    private func hideInactiveTabs(in group: TabGroup, keeping activeTab: TabItem) {
        let allManagedIDs = managedWindowIDs
        let ungroupedVisiblePIDs = Set(
            WindowDiscoveryService.listExternalWindows(excludingWindowIDs: allManagedIDs).map(\.pid)
        )
        var hiddenPIDs: Set<pid_t> = []

        for other in group.tabs where other.id != activeTab.id {
            if other.pid != activeTab.pid {
                if hiddenPIDs.contains(other.pid) { continue }
                // Use instant 0ms app.hide() whenever this PID has no visible ungrouped windows outside MTab.
                if !ungroupedVisiblePIDs.contains(other.pid),
                   let app = NSRunningApplication(processIdentifier: other.pid) {
                    recentlyHiddenAtByPID[other.pid] = Date()
                    app.hide()
                    hiddenPIDs.insert(other.pid)
                    continue
                }
            } else {
                // Same PID (e.g., multiple 梦幻西游 windows in one process):
                // if it fits behind the active tab, keep it stacked with zero animation!
                if other.size.width <= activeTab.size.width + 4 &&
                    other.size.height <= activeTab.size.height + 4 {
                    continue
                }
            }

            if let otherAX = other.axElement, !AccessibilityService.isMinimized(otherAX) {
                AccessibilityService.setMinimized(true, of: otherAX)
            }
        }
    }

    @discardableResult
    private func unhideIfNeeded(pid: pid_t) -> Bool {
        if let app = NSRunningApplication(processIdentifier: pid), app.isHidden {
            app.unhide()
            return true
        }
        return false
    }

    public func setBackdropMode(_ mode: BackdropMode, for group: TabGroup) {
        group.backdropMode = mode
        for tab in group.tabs {
            unhideIfNeeded(pid: tab.pid)
            if let ax = tab.axElement, AccessibilityService.isMinimized(ax) {
                AccessibilityService.setMinimized(false, of: ax)
            }
            if mode != .cornerHide && tab.id != group.activeTab?.id, let ax = tab.axElement {
                AccessibilityService.setPosition(group.windowAnchorAX, of: ax)
            }
        }
        if let active = group.activeTab {
            activateTab(active, in: group)
        } else {
            panelControllers[group.id]?.syncLayout(elevateToFloating: group.isPinnedOnTop, reorderAboveActive: false)
        }
    }

    /// Keeps MTab aligned if the user moves, resizes, or maximizes/zooms the active app window directly.
    private func syncActiveWindowGeometryIfChanged(tab: TabItem, ax: AXUIElement, in group: TabGroup) {
        guard let pos = AccessibilityService.position(of: ax),
              let size = AccessibilityService.size(of: ax) else {
            return
        }

        let posChanged = hypot(pos.x - group.windowAnchorAX.x, pos.y - group.windowAnchorAX.y) > 1.5
        let sizeChanged = abs(size.width - tab.size.width) > 1.5 || abs(size.height - tab.size.height) > 1.5
        guard posChanged || sizeChanged else { return }

        var fittedAnchor = pos
        var fittedSize = size

        // If the user zoomed/maximized the inner window (e.g., double-clicking its titlebar),
        // reserve room at the top for MTab's Tab Bar and keep the outer bezel within visible screen bounds.
        let cocoaCenter = ScreenGeometry.cocoaPoint(fromAXPoint: CGPoint(x: pos.x + size.width / 2, y: pos.y + size.height / 2))
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(cocoaCenter) }) ?? NSScreen.main ?? NSScreen.screens.first {
            let visibleAX = ScreenGeometry.axRect(fromCocoaRect: screen.visibleFrame)
            let minAnchorY = visibleAX.minY + ScreenGeometry.tabBarHeight
            let minAnchorX = visibleAX.minX + ScreenGeometry.containerBezel
            let maxWidth = max(ScreenGeometry.minTabBarWidth, visibleAX.width - ScreenGeometry.containerBezel * 2)

            // Save pre-zoom bounds if the user just zoomed/maximized this window via its own titlebar.
            let becameZoomed = size.width >= visibleAX.width * 0.85 && size.height >= visibleAX.height * 0.80
            let wasSmall = tab.size.width < visibleAX.width * 0.82 || tab.size.height < visibleAX.height * 0.78
            if becameZoomed && wasSmall && preZoomFramesByTabID[tab.id] == nil {
                preZoomFramesByTabID[tab.id] = (group.windowAnchorAX, tab.size)
            }

            if pos.y < minAnchorY - 1 {
                fittedAnchor.y = minAnchorY
            }
            if pos.x < minAnchorX - 1 && size.width > maxWidth - 20 {
                fittedAnchor.x = minAnchorX
            }

            let maxHeight = max(200, visibleAX.maxY - fittedAnchor.y - ScreenGeometry.containerBezel)
            if size.width > maxWidth + 1 {
                fittedSize.width = maxWidth
            }
            if size.height > maxHeight + 1 {
                fittedSize.height = maxHeight
            }

            if hypot(fittedAnchor.x - pos.x, fittedAnchor.y - pos.y) > 1 ||
                abs(fittedSize.width - size.width) > 1 ||
                abs(fittedSize.height - size.height) > 1 {
                suppressAXSyncUntil[group.id] = Date().addingTimeInterval(0.35)
                if abs(fittedSize.width - size.width) > 1 || abs(fittedSize.height - size.height) > 1 {
                    AccessibilityService.setSize(fittedSize, of: ax)
                }
                if hypot(fittedAnchor.x - pos.x, fittedAnchor.y - pos.y) > 1 {
                    AccessibilityService.setPosition(fittedAnchor, of: ax)
                }
                fittedSize = AccessibilityService.size(of: ax) ?? fittedSize
                fittedAnchor = AccessibilityService.position(of: ax) ?? fittedAnchor
            }
        }

        group.windowAnchorAX = fittedAnchor
        tab.size = fittedSize
        panelControllers[group.id]?.syncLayout(
            elevateToFloating: group.isPinnedOnTop,
            reorderAboveActive: isGroupFocused(group)
        )
    }

    public func toggleMaximizeGroup(_ group: TabGroup) {
        guard let active = group.activeTab,
              let ax = AccessibilityService.axWindow(for: active.cgWindowID, pid: active.pid) ?? active.axElement else {
            return
        }

        let cocoaCenter = ScreenGeometry.cocoaPoint(
            fromAXPoint: CGPoint(
                x: group.windowAnchorAX.x + active.size.width / 2,
                y: group.windowAnchorAX.y + active.size.height / 2
            )
        )
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(cocoaCenter) }) ?? NSScreen.main ?? NSScreen.screens.first else {
            return
        }

        let visibleAX = ScreenGeometry.axRect(fromCocoaRect: screen.visibleFrame)
        let maxAnchor = CGPoint(
            x: visibleAX.minX + ScreenGeometry.containerBezel,
            y: visibleAX.minY + ScreenGeometry.tabBarHeight
        )
        let maxSize = CGSize(
            width: visibleAX.width - ScreenGeometry.containerBezel * 2,
            height: visibleAX.height - ScreenGeometry.tabBarHeight - ScreenGeometry.containerBezel
        )

        let isAlreadyMaximized =
            active.size.width >= maxSize.width - 80 &&
            active.size.height >= maxSize.height - 80 &&
            hypot(group.windowAnchorAX.x - maxAnchor.x, group.windowAnchorAX.y - maxAnchor.y) < 80

        suppressAXSyncUntil[group.id] = Date().addingTimeInterval(0.45)

        if isAlreadyMaximized {
            let saved = preZoomFramesByTabID.removeValue(forKey: active.id) ?? (
                anchorAX: CGPoint(x: visibleAX.minX + 120, y: visibleAX.minY + 90),
                size: CGSize(width: min(960, maxSize.width), height: min(680, maxSize.height))
            )
            AccessibilityService.setPosition(saved.anchorAX, of: ax)
            AccessibilityService.setSize(saved.size, of: ax)
            group.windowAnchorAX = AccessibilityService.position(of: ax) ?? saved.anchorAX
            active.size = AccessibilityService.size(of: ax) ?? saved.size
        } else {
            preZoomFramesByTabID[active.id] = (group.windowAnchorAX, active.size)
            AccessibilityService.setPosition(maxAnchor, of: ax)
            AccessibilityService.setSize(maxSize, of: ax)
            group.windowAnchorAX = AccessibilityService.position(of: ax) ?? maxAnchor
            active.size = AccessibilityService.size(of: ax) ?? maxSize
        }

        panelControllers[group.id]?.syncLayout(
            elevateToFloating: group.isPinnedOnTop,
            reorderAboveActive: true
        )
    }

    /// Moves windows in a group when the user drags the MTab Tab Bar panel.
    public func handleTabBarDragged(group: TabGroup, newAnchorAX: CGPoint, moveAllWindows: Bool) {
        group.windowAnchorAX = newAnchorAX
        suppressAXSyncUntil[group.id] = Date().addingTimeInterval(moveAllWindows ? 0.55 : 0.35)

        if moveAllWindows {
            if group.backdropMode == .cornerHide {
                // Keep inactive tabs parked in the corner; only move the active window.
                if let active = group.activeTab, let ax = active.axElement {
                    AccessibilityService.setPosition(newAnchorAX, of: ax)
                }
            } else {
                for tab in group.tabs {
                    if let ax = tab.axElement {
                        AccessibilityService.setPosition(newAnchorAX, of: ax)
                    }
                }
            }
            panelControllers[group.id]?.syncBackdropFrameOnly()
        } else if let active = group.activeTab, let ax = active.axElement {
            AccessibilityService.setPosition(newAnchorAX, of: ax)
        }
    }

    private func alignTab(_ tab: TabItem, to anchorAX: CGPoint, groupID: UUID) {
        guard let ax = tab.axElement else { return }
        suppressAXSyncUntil[groupID] = Date().addingTimeInterval(0.3)
        let currentPos = AccessibilityService.position(of: ax)
        if currentPos == nil || hypot(currentPos!.x - anchorAX.x, currentPos!.y - anchorAX.y) > 1 {
            AccessibilityService.setPosition(anchorAX, of: ax)
        }
    }

    // MARK: - AX Observers & Liveness

    private func installAXObserver(for item: TabItem, in group: TabGroup) {
        guard let ax = item.axElement else { return }
        let groupID = group.id
        let observer = WindowAXObserver(pid: item.pid, cgWindowID: item.cgWindowID, element: ax) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleWindowAXEvent(event, groupID: groupID)
            }
        }
        if let observer {
            observers[item.cgWindowID] = observer
        }
    }

    private func handleWindowAXEvent(_ event: WindowAXObserver.Event, groupID: UUID) {
        guard let group = groups.first(where: { $0.id == groupID }) else { return }

        switch event {
        case .moved(let wid):
            if let until = suppressAXSyncUntil[groupID], Date() < until { return }
            guard group.activeTab?.cgWindowID == wid,
                  let tab = group.activeTab,
                  let ax = tab.axElement else { return }
            syncActiveWindowGeometryIfChanged(tab: tab, ax: ax, in: group)

        case .resized(let wid):
            guard let tab = group.tabs.first(where: { $0.cgWindowID == wid }),
                  let ax = tab.axElement else { return }
            if group.activeTab?.cgWindowID == wid {
                if let until = suppressAXSyncUntil[groupID], Date() < until { return }
                syncActiveWindowGeometryIfChanged(tab: tab, ax: ax, in: group)
            } else if let newSize = AccessibilityService.size(of: ax) {
                tab.size = newSize
            }

        case .titleChanged(let wid):
            guard let tab = group.tabs.first(where: { $0.cgWindowID == wid }),
                  let ax = tab.axElement,
                  let newTitle = AccessibilityService.title(of: ax) else { return }
            tab.title = newTitle

        case .destroyed(let wid):
            if let tab = group.tabs.first(where: { $0.cgWindowID == wid }),
               let app = NSRunningApplication(processIdentifier: tab.pid),
               !app.isTerminated {
                let recentlyHidden = recentlyHiddenAtByPID[tab.pid].map { Date().timeIntervalSince($0) < 1.5 } ?? false
                if app.isHidden || recentlyHidden || AccessibilityService.axWindow(for: wid, pid: tab.pid) != nil {
                    return
                }
            }
            detachTab(cgWindowID: wid, from: group, restorePositionOffset: false)
        }
    }

    // MARK: - Focus & Z-Order Synchronization

    private func observeWorkspaceActivation() {
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let activatedPID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.syncFocusFromSystem(fromActivation: true)
                if let activatedPID,
                   self.groups.contains(where: { $0.isMinimized && $0.tabs.contains(where: { $0.pid == activatedPID }) }) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in
                        self?.syncFocusFromSystem(fromActivation: true)
                    }
                }
            }
        }
    }

    private func startTimers() {
        livenessTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.runPeriodicMaintenance()
            }
        }

        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let trusted = AccessibilityService.isTrusted(prompt: false)
                if trusted != self.hasAccessibilityPermission {
                    self.refreshPermissionAndStartMonitor(promptIfNeeded: false)
                }
            }
        }
    }

    private func runPeriodicMaintenance() {
        guard !isDraggingExternalWindow else { return }

        // Verify all managed windows still exist & sync titles/sizes for apps like Wine/Highball
        // that may not emit every AX notification reliably.
        let onScreenIDs = Set(
            (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
                .compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
        )

        for group in groups {
            var removedAny = false
            for tab in group.tabs {
                let app = NSRunningApplication(processIdentifier: tab.pid)
                let isProcessDead = (app == nil) || (app?.isTerminated == true)
                let isHiddenApp = (app?.isHidden == true)
                let recentlyHidden = recentlyHiddenAtByPID[tab.pid].map { Date().timeIntervalSince($0) < 1.5 } ?? false

                if isProcessDead || (!isHiddenApp && !recentlyHidden && !onScreenIDs.contains(tab.cgWindowID) && AccessibilityService.axWindow(for: tab.cgWindowID, pid: tab.pid) == nil) {
                    observers.removeValue(forKey: tab.cgWindowID)
                    group.removeTab(cgWindowID: tab.cgWindowID)
                    removedAny = true
                    continue
                }
                if isHiddenApp {
                    continue
                }
                if let ax = tab.axElement {
                    if let t = AccessibilityService.title(of: ax), !t.isEmpty, t != tab.title {
                        tab.title = t
                    }
                    if !group.isMinimized,
                       tab.id == group.activeTab?.id,
                       Date() >= (suppressAXSyncUntil[group.id] ?? .distantPast),
                       !(panelControllers[group.id]?.isActivelyDragging ?? false) {
                        syncActiveWindowGeometryIfChanged(tab: tab, ax: ax, in: group)
                    }
                }
            }
            if removedAny {
                if let next = group.activeTab {
                    activateTab(next, in: group)
                } else {
                    panelControllers[group.id]?.syncLayout(elevateToFloating: group.isPinnedOnTop, reorderAboveActive: false)
                }
            }
        }

        syncFocusFromSystem()
        refreshDockBadges()
    }

    private func refreshDockBadges() {
        guard groups.contains(where: { !$0.tabs.isEmpty }) else { return }
        let snapshot = DockBadgeService.fetchBadges()
        for group in groups {
            for tab in group.tabs {
                let bundleURL = NSRunningApplication(processIdentifier: tab.pid)?.bundleURL
                let newBadge = snapshot.badge(forAppURL: bundleURL, appName: tab.appName)
                if tab.badgeLabel != newBadge {
                    tab.badgeLabel = newBadge
                }
            }
        }
    }

    private func syncFocusFromSystem(fromActivation: Bool = false) {
        guard !isDraggingExternalWindow, Date() >= isSwitchingTabUntil else { return }

        if let focused = AccessibilityService.focusedWindow() {
            if let matchedGroup = groups.first(where: { $0.contains(cgWindowID: focused.cgWindowID) }) {
                if matchedGroup.isMinimized {
                    if fromActivation {
                        if let clickedTab = matchedGroup.tabs.first(where: { $0.cgWindowID == focused.cgWindowID }) {
                            matchedGroup.activeTabID = clickedTab.id
                        }
                        restoreGroup(id: matchedGroup.id)
                    }
                    return
                }
                lastFocusedGroupID = matchedGroup.id
                if matchedGroup.activeTab?.cgWindowID != focused.cgWindowID,
                   let tab = matchedGroup.tabs.first(where: { $0.cgWindowID == focused.cgWindowID }) {
                    activateTab(tab, in: matchedGroup)
                    return
                }
                syncAllPanelZOrders(focusedGroupID: matchedGroup.id)
                return
            }
        }

        let selfFront = NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        if selfFront {
            syncAllPanelZOrders(focusedGroupID: lastFocusedGroupID)
        } else {
            syncAllPanelZOrders(focusedGroupID: nil)
        }
    }

    private func isGroupFocused(_ group: TabGroup) -> Bool {
        if let focused = AccessibilityService.focusedWindow(),
           group.contains(cgWindowID: focused.cgWindowID) {
            return true
        }
        return false
    }

    private func syncAllPanelZOrders(focusedGroupID: UUID?) {
        for group in groups {
            let elevate = isDraggingExternalWindow || group.isPinnedOnTop
            let reorder = (group.id == focusedGroupID)
            panelControllers[group.id]?.syncLayout(
                elevateToFloating: elevate,
                reorderAboveActive: reorder
            )
        }
    }

    // MARK: - GlobalEventMonitorDelegate

    public func shouldInterceptControlTab() -> Bool {
        // 1. Check if focused external window belongs to a group with >= 2 tabs.
        if let focused = AccessibilityService.focusedWindow(),
           let group = groups.first(where: { $0.contains(cgWindowID: focused.cgWindowID) }) {
            return group.tabs.count >= 2
        }
        // 2. Or if MTab itself is frontmost and its most recent group has >= 2 tabs.
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
           let target = targetGroupForShortcut(),
           target.tabs.count >= 2 {
            return true
        }
        return false
    }

    public func handleControlTab(reverse: Bool) {
        let targetGroup: TabGroup?
        if let focused = AccessibilityService.focusedWindow(),
           let matched = groups.first(where: { $0.contains(cgWindowID: focused.cgWindowID) }) {
            targetGroup = matched
        } else {
            targetGroup = targetGroupForShortcut()
        }

        guard let group = targetGroup, group.tabs.count >= 2 else { return }
        guard let nextTab = reverse ? group.selectPreviousTab() : group.selectNextTab() else { return }
        activateTab(nextTab, in: group)
    }

    public func handleControlNumberTab(index: Int) {
        let targetGroup: TabGroup?
        if let focused = AccessibilityService.focusedWindow(),
           let matched = groups.first(where: { $0.contains(cgWindowID: focused.cgWindowID) }) {
            targetGroup = matched
        } else {
            targetGroup = targetGroupForShortcut()
        }

        guard let group = targetGroup, let chosen = group.selectTab(at: index) else { return }
        activateTab(chosen, in: group)
    }

    public func handleCaptureActiveWindowShortcut() {
        guard let focused = AccessibilityService.focusedWindow() else { return }
        let selfPID = ProcessInfo.processInfo.processIdentifier
        guard focused.pid != selfPID else { return }

        let group = targetGroupForShortcut() ?? createGroup()
        addWindow(cgWindowID: focused.cgWindowID, pid: focused.pid, to: group, activate: true, snapToGroupAnchor: false)
    }

    public func recoverCornerParkedWindows() {
        let external = WindowDiscoveryService.listExternalWindows(excludingWindowIDs: managedWindowIDs)
        let screenFramesAX = NSScreen.screens.map { ScreenGeometry.axRect(fromCocoaRect: $0.frame) }
        guard let mainVisible = NSScreen.main?.visibleFrame ?? NSScreen.screens.first?.visibleFrame else { return }
        let mainAX = ScreenGeometry.axRect(fromCocoaRect: mainVisible)

        var recoveredCount = 0
        for win in external {
            let isAtCorner = screenFramesAX.contains { screenAX in
                win.boundsAX.origin.x >= screenAX.maxX - 90 ||
                win.boundsAX.origin.y >= screenAX.maxY - 90 ||
                win.boundsAX.origin.x <= screenAX.minX - win.boundsAX.width + 90
            }
            guard isAtCorner,
                  let ax = AccessibilityService.axWindow(for: win.cgWindowID, pid: win.pid) else {
                continue
            }
            let target = CGPoint(
                x: mainAX.minX + 120 + CGFloat(recoveredCount * 28),
                y: mainAX.minY + 80 + CGFloat(recoveredCount * 28)
            )
            AccessibilityService.setPosition(target, of: ax)
            AccessibilityService.raiseAndActivate(ax, pid: win.pid)
            recoveredCount += 1
        }
    }

    public func handleNewGroupShortcut() {
        _ = createGroup()
    }

    private func targetGroupForShortcut() -> TabGroup? {
        if let lastFocusedGroupID,
           let matched = groups.first(where: { $0.id == lastFocusedGroupID }) {
            return matched
        }
        return groups.first
    }

    // MARK: - External Window Drag-to-Drop & Cmd+Drag Merge

    public func handleExternalWindowDragUpdate(
        cgWindowID: CGWindowID,
        pid: pid_t,
        boundsAX: CGRect,
        cursorAX: CGPoint,
        isCommandHeld: Bool
    ) {
        if !isDraggingExternalWindow {
            isDraggingExternalWindow = true
            for group in groups where !group.isMinimized {
                panelControllers[group.id]?.syncLayout(elevateToFloating: true, reorderAboveActive: false)
            }
        }

        let hitGroup = matchingDropGroup(boundsAX: boundsAX, cursorAX: cursorAX, excludingContaining: cgWindowID)
        for group in groups {
            group.isDropHighlighted = (group.id == hitGroup?.id)
        }

        if hitGroup == nil && isCommandHeld,
           let target = WindowDiscoveryService.topmostExternalWindow(atAXPoint: cursorAX, excludingWindowIDs: [cgWindowID]) {
            if let existingGroup = groups.first(where: { $0.contains(cgWindowID: target.cgWindowID) }) {
                mergeOverlay.show(aroundAXRect: target.boundsAX, message: "并入「\(existingGroup.name)」")
            } else {
                mergeOverlay.show(aroundAXRect: target.boundsAX, message: "合并「\(target.appName)」")
            }
        } else {
            mergeOverlay.hide()
        }
    }

    public func handleExternalWindowDragEnd(
        cgWindowID: CGWindowID,
        pid: pid_t,
        boundsAX: CGRect,
        cursorAX: CGPoint,
        isCommandHeld: Bool
    ) {
        let hitGroup = matchingDropGroup(boundsAX: boundsAX, cursorAX: cursorAX, excludingContaining: cgWindowID)

        for group in groups {
            group.isDropHighlighted = false
        }
        mergeOverlay.hide()
        isDraggingExternalWindow = false

        if let hitGroup {
            addWindow(cgWindowID: cgWindowID, pid: pid, to: hitGroup, activate: true)
            return
        }

        if isCommandHeld,
           let target = WindowDiscoveryService.topmostExternalWindow(atAXPoint: cursorAX, excludingWindowIDs: [cgWindowID]) {
            if let existingGroup = groups.first(where: { $0.contains(cgWindowID: target.cgWindowID) }) {
                addWindow(cgWindowID: cgWindowID, pid: pid, to: existingGroup, activate: true)
            } else {
                let newGroup = createGroup()
                addWindow(
                    cgWindowID: target.cgWindowID,
                    pid: target.pid,
                    to: newGroup,
                    activate: false,
                    snapToGroupAnchor: false
                )
                addWindow(
                    cgWindowID: cgWindowID,
                    pid: pid,
                    to: newGroup,
                    activate: true,
                    snapToGroupAnchor: true
                )
            }
            return
        }

        syncFocusFromSystem()
    }

    public func handleExternalWindowDragCancelled() {
        for group in groups {
            group.isDropHighlighted = false
        }
        mergeOverlay.hide()
        isDraggingExternalWindow = false
        syncFocusFromSystem()
    }

    public func handleExternalMouseUp(pid: pid_t) {
        // When clicking inside a managed app (e.g., reading an unread chat in WeChat/QQ/DingTalk),
        // refresh Dock badges shortly after so cleared badges disappear right away.
        guard groups.contains(where: { $0.tabs.contains(where: { $0.pid == pid }) }) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.refreshDockBadges()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.refreshDockBadges()
        }
    }

    public func handleActiveWindowTitlebarDoubleClick(cgWindowID: CGWindowID, cursorAX: CGPoint) -> Bool {
        guard let group = groups.first(where: { $0.activeTab?.cgWindowID == cgWindowID }),
              let active = group.activeTab,
              preZoomFramesByTabID[active.id] != nil else {
            return false
        }
        // Only intercept double-clicks in the top titlebar strip (~42pt) of the maximized inner window.
        guard cursorAX.y >= group.windowAnchorAX.y,
              cursorAX.y <= group.windowAnchorAX.y + 44 else {
            return false
        }
        toggleMaximizeGroup(group)
        return true
    }

    private func matchingDropGroup(boundsAX: CGRect, cursorAX: CGPoint, excludingContaining wid: CGWindowID) -> TabGroup? {
        let cursorCocoa = ScreenGeometry.cocoaPoint(fromAXPoint: cursorAX)
        let titleStripAX = CGRect(x: boundsAX.origin.x, y: boundsAX.origin.y, width: boundsAX.width, height: 48)
        let titleStripCocoa = ScreenGeometry.cocoaRect(fromAXRect: titleStripAX)

        for group in groups {
            if group.isMinimized { continue }
            if group.contains(cgWindowID: wid) { continue }
            guard let dropRect = panelControllers[group.id]?.dropZoneCocoaRect() else { continue }
            if dropRect.contains(cursorCocoa) || dropRect.intersects(titleStripCocoa) {
                return group
            }
        }
        return nil
    }

    public var isUpdateBusy: Bool {
        isCheckingUpdate || isInstallingUpdate
    }

    public var updateMenuTitle: String {
        if isInstallingUpdate {
            return "正在下载更新…"
        }
        if let availableUpdate {
            return "发现新版本 v\(availableUpdate.version)…"
        }
        if isCheckingUpdate {
            return "正在检查更新…"
        }
        return "检查更新… (v\(UpdateService.currentAppVersion))"
    }

    public func checkForUpdates(interactive: Bool) async {
        if isInstallingUpdate {
            if interactive {
                updateProgressWindowController?.showWindow(nil)
                updateProgressWindowController?.window?.makeKeyAndOrderFront(nil)
                NSApp.activate()
            }
            return
        }
        guard !isCheckingUpdate else { return }
        isCheckingUpdate = true
        defer { isCheckingUpdate = false }

        do {
            let result = try await UpdateService.checkForUpdates()
            switch result {
            case .updateAvailable(let current, let latest):
                availableUpdate = latest
                if interactive {
                    showUpdateAvailableAlert(current: current, latest: latest)
                }
            case .upToDate(let current):
                availableUpdate = nil
                if interactive {
                    showUpdateInfoAlert(
                        title: "已是最新版本",
                        message: "当前 v\(current) 已是最新版本。"
                    )
                }
            }
        } catch {
            if interactive {
                showUpdateErrorAlert(
                    title: "检查更新失败",
                    message: "网络连接失败，请稍后重试或前往发布页下载。",
                    releaseURL: UpdateService.releasesPageURL
                )
            }
        }
    }

    private func showUpdateAvailableAlert(current: String, latest: ReleaseInfo) {
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "发现新版本 \(latest.tagName)"
        let trimmedNotes = latest.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let notesPreview = trimmedNotes.isEmpty ? "" : "\n\n更新内容：\n\(String(trimmedNotes.prefix(400)))"
        alert.informativeText = "当前版本：v\(current)\n最新版本：v\(latest.version)\(notesPreview)"
        if latest.autoInstallURL != nil {
            alert.addButton(withTitle: "立即更新")
            alert.addButton(withTitle: "打开发布页")
            alert.addButton(withTitle: "暂不更新")
        } else {
            alert.addButton(withTitle: "前往下载")
            alert.addButton(withTitle: "暂不更新")
        }

        let response = alert.runModal()
        if latest.autoInstallURL != nil {
            if response == .alertFirstButtonReturn {
                startInAppUpdate(for: latest)
            } else if response == .alertSecondButtonReturn {
                NSWorkspace.shared.open(latest.releaseURL)
            }
        } else if response == .alertFirstButtonReturn {
            NSWorkspace.shared.open(latest.releaseURL)
        }
    }

    private func startInAppUpdate(for release: ReleaseInfo) {
        guard !isInstallingUpdate, let assetURL = release.autoInstallURL else { return }
        isInstallingUpdate = true

        let progressController = UpdateProgressWindowController(version: release.version)
        progressController.state.statusText = "正在下载 MTab v\(release.version)…"
        progressController.state.progress = nil
        progressController.state.detailText = "正在连接…"
        progressController.onCancel = { [weak self] in
            self?.updateInstallTask?.cancel()
        }
        updateProgressWindowController = progressController
        progressController.showWindow(nil)
        progressController.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()

        updateInstallTask = Task { [weak self] in
            guard let self else { return }
            var stagingDir: URL?
            var handedOffToUpdater = false

            defer {
                if !handedOffToUpdater, let stagingDir {
                    try? FileManager.default.removeItem(at: stagingDir)
                }
                self.updateProgressWindowController?.close()
                self.updateProgressWindowController = nil
                self.updateInstallTask = nil
                self.isInstallingUpdate = false
            }

            do {
                let targetAppURL = UpdateService.targetInstallURL()
                let targetParent = targetAppURL.deletingLastPathComponent()
                guard FileManager.default.isWritableFile(atPath: targetParent.path) else {
                    throw UpdateInstallerError.targetNotWritable(targetParent.path)
                }

                let tempDir = try UpdateService.makeStagingDirectory()
                stagingDir = tempDir

                let filename = assetURL.lastPathComponent.isEmpty ? "MTab-update.zip" : assetURL.lastPathComponent
                let archiveURL = tempDir.appendingPathComponent(filename)
                let downloader = UpdateDownloader()
                let progressState = progressController.state

                _ = try await downloader.download(from: assetURL, to: archiveURL) { progress in
                    Task { @MainActor in
                        progressState.progress = progress.fractionCompleted
                        progressState.detailText = Self.formatDownloadProgress(progress)
                    }
                }

                try Task.checkCancellation()

                progressController.state.canCancel = false
                progressController.state.progress = nil
                progressController.state.statusText = "正在解压并安装…"
                progressController.state.detailText = "即将自动重启 MTab"

                let preparedAppURL = try await UpdateService.prepareAppBundle(fromArchive: archiveURL, stagingDir: tempDir)
                try UpdateService.launchReplaceAndRelaunch(
                    preparedAppURL: preparedAppURL,
                    targetAppURL: targetAppURL,
                    stagingDir: tempDir
                )
                handedOffToUpdater = true
                NSApp.terminate(nil)
            } catch is CancellationError {
                // User cancelled download; cleanup happens in defer.
            } catch {
                showUpdateErrorAlert(
                    title: "自动更新失败",
                    message: error.localizedDescription,
                    releaseURL: release.releaseURL
                )
            }
        }
    }

    private static func formatDownloadProgress(_ progress: UpdateDownloadProgress) -> String {
        let received = ByteCountFormatter.string(fromByteCount: progress.receivedBytes, countStyle: .file)
        if progress.totalBytes > 0, let fraction = progress.fractionCompleted {
            let total = ByteCountFormatter.string(fromByteCount: progress.totalBytes, countStyle: .file)
            let percent = Int((fraction * 100).rounded())
            return "\(percent)%（\(received) / \(total)）"
        }
        return "已下载 \(received)"
    }

    private func showUpdateInfoAlert(title: String, message: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    private func showUpdateErrorAlert(title: String, message: String, releaseURL: URL) {
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "打开发布页")
        alert.addButton(withTitle: "关闭")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(releaseURL)
        }
    }
}
