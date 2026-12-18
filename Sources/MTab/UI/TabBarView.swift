import AppKit
import MTabCore
import SwiftUI

enum PanelDragPhase {
    case began
    case changed(CGSize)
    case ended(CGSize?)
}

struct TabBarView: View {
    @ObservedObject var group: TabGroup
    @ObservedObject var manager: TabGroupManager
    var onDragSession: (PanelDragPhase) -> Void
    var onDoubleClickBar: () -> Void = {}

    @State private var showWindowPicker = false
    @State private var hoveredTabID: UUID?
    @State private var draggingTabID: UUID?
    @State private var dragStartIndex: Int?
    @State private var dragTargetIndex: Int?
    @State private var dragOffsetX: CGFloat = 0
    @State private var frozenTabFrames: [UUID: CGRect] = [:]
    @State private var settledTabID: UUID?
    @State private var settledOffsetX: CGFloat = 0
    @State private var tabFrames: [UUID: CGRect] = [:]
    @State private var isRenamingGroup = false
    @State private var renameDraft = ""
    @State private var isHoveringTrafficLights = false

    var body: some View {
        Group {
            if group.tabs.isEmpty {
                emptyDropZoneView
            } else {
                compactTabBarView
            }
        }
        .animation(.easeOut(duration: 0.15), value: group.isDropHighlighted)
    }

    // MARK: - Empty Drop Zone

    private var emptyDropZoneView: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                trafficLightControls

                HStack(spacing: 6) {
                    Image(systemName: "rectangle.stack.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)

                    Text(group.name)
                        .font(.system(size: 12, weight: .semibold))

                    Spacer()
                }
                .overlay(WindowDragArea(onDragSession: onDragSession, onDoubleClick: onDoubleClickBar))

                pinButton
                addButton
                newGroupButton
                groupMenuButton
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)

            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        group.isDropHighlighted ? Color.accentColor : Color.secondary.opacity(0.38),
                        style: StrokeStyle(lineWidth: group.isDropHighlighted ? 2 : 1.2, dash: [6, 4])
                    )
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(group.isDropHighlighted ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.03))
                    )

                VStack(spacing: 4) {
                    Text(group.isDropHighlighted ? "松手加入「\(group.name)」" : "拖入窗口，或按住 ⌘ 叠窗成组")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(group.isDropHighlighted ? Color.accentColor : .primary)

                    Text("⌃Tab 切换 · ⌥⌘T 收当前窗")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VisualEffectSurface(material: .hudWindow, cornerRadius: 12))
        .overlay(
            WindowDragArea(onDragSession: onDragSession, onDoubleClick: onDoubleClickBar)
                .padding(.top, 36)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    group.isDropHighlighted ? Color.accentColor : Color.primary.opacity(0.14),
                    lineWidth: group.isDropHighlighted ? 2 : 1
                )
        )
    }

    // MARK: - Populated Compact Tab Bar

    private var compactTabBarView: some View {
        ZStack {
            HStack(spacing: 4) {
                trafficLightControls
                    .padding(.leading, 8)

                // Dedicated draggable grip area (full bar height, easy to grab)
                ZStack {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    WindowDragArea(onDragSession: onDragSession, onDoubleClick: onDoubleClickBar)
                }
                .frame(width: 24, height: 36)
                .contentShape(Rectangle())

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        tabPillsRow
                        WindowDragArea(onDragSession: onDragSession, onDoubleClick: onDoubleClickBar)
                            .frame(minWidth: 16, maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(.vertical, 4)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            tabPillsRow
                        }
                        .padding(.vertical, 4)
                    }
                }
                .coordinateSpace(name: "TabStripSpace")
                .onPreferenceChange(TabFramesPreferenceKey.self) { frames in
                    if draggingTabID == nil {
                        tabFrames = frames
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

                Divider()
                    .frame(height: 18)

                HStack(spacing: 4) {
                    pinButton
                    addButton
                    newGroupButton
                    groupMenuButton
                }
                .padding(.trailing, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(VisualEffectSurface(material: .titlebar, cornerRadius: 11, topCornersOnly: true))
            .overlay(
                TopRoundedShape(radius: 11)
                    .strokeBorder(
                        group.isDropHighlighted ? Color.accentColor : Color.primary.opacity(0.16),
                        lineWidth: group.isDropHighlighted ? 2 : 1
                    )
            )

            if group.isDropHighlighted {
                HStack(spacing: 6) {
                    Image(systemName: "plus.square.on.square")
                    Text("松手加入「\(group.name)」")
                        .font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.accentColor))
                .foregroundStyle(.white)
                .shadow(radius: 4)
                .allowsHitTesting(false)
            }
        }
    }

    private var tabPillsRow: some View {
        ForEach(Array(group.tabs.enumerated()), id: \.element.id) { index, tab in
            tabPill(tab: tab, index: index)
        }
    }

    private func tabPill(tab: TabItem, index: Int) -> some View {
        let isActive = group.activeTab?.id == tab.id
        let isHovered = hoveredTabID == tab.id
        let isDragging = draggingTabID == tab.id
        let offsetX = computeTabOffsetX(tab: tab, index: index, isDragging: isDragging)
        let fillColor = pillFillColor(isActive: isActive, isHovered: isHovered, isDragging: isDragging)
        let borderColor = pillBorderColor(isActive: isActive, isDragging: isDragging)

        return HStack(spacing: 6) {
            TabPillLabelView(tab: tab, isActive: isActive, isHovered: isHovered) {
                manager.detachTab(id: tab.id, from: group)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(fillColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
        .background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: TabFramesPreferenceKey.self,
                    value: [tab.id: geo.frame(in: .named("TabStripSpace"))]
                )
            }
        )
        .scaleEffect(isDragging ? 1.03 : 1.0)
        .shadow(
            color: Color.black.opacity(isDragging ? 0.16 : 0),
            radius: isDragging ? 5 : 0,
            x: 0,
            y: isDragging ? 2 : 0
        )
        .offset(x: offsetX, y: 0)
        .zIndex(isDragging ? 20 : (isActive ? 2 : 1))
        .animation(isDragging ? nil : .spring(response: 0.22, dampingFraction: 0.86), value: dragTargetIndex)
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredTabID = hovering ? tab.id : (hoveredTabID == tab.id ? nil : hoveredTabID)
        }
        .onTapGesture {
            manager.activateTab(tab, in: group)
        }
        .gesture(tabDragGesture(for: tab))
        .contextMenu {
            tabContextMenu(tab: tab, index: index)
        }
    }

    @ViewBuilder
    private func tabContextMenu(tab: TabItem, index: Int) -> some View {
        Button(index < 9 ? "切换到此标签（⌃\(index + 1)）" : "切换到此标签（\(index + 1)）") {
            manager.activateTab(tab, in: group)
        }
        Button("移出标签组") {
            manager.detachTab(id: tab.id, from: group)
        }
        Button("移到新建标签组") {
            let newGroup = manager.createGroup()
            manager.addWindow(
                cgWindowID: tab.cgWindowID,
                pid: tab.pid,
                to: newGroup,
                activate: true,
                snapToGroupAnchor: false
            )
        }
    }

    private func computeTabOffsetX(tab: TabItem, index: Int, isDragging: Bool) -> CGFloat {
        if isDragging {
            return dragOffsetX
        }
        if tab.id == settledTabID {
            return settledOffsetX
        }
        guard let startIdx = dragStartIndex,
              let targetIdx = dragTargetIndex,
              let draggedID = draggingTabID,
              let draggedWidth = frozenTabFrames[draggedID]?.width else {
            return 0
        }
        let shift = draggedWidth + 4
        if startIdx < targetIdx, index > startIdx, index <= targetIdx {
            return -shift
        }
        if startIdx > targetIdx, index >= targetIdx, index < startIdx {
            return shift
        }
        return 0
    }

    private func pillFillColor(isActive: Bool, isHovered: Bool, isDragging: Bool) -> Color {
        if isDragging { return Color.accentColor.opacity(0.30) }
        if isActive { return Color.accentColor.opacity(0.22) }
        if isHovered { return Color.primary.opacity(0.08) }
        return Color.primary.opacity(0.03)
    }

    private func pillBorderColor(isActive: Bool, isDragging: Bool) -> Color {
        if isActive || isDragging { return Color.accentColor.opacity(0.55) }
        return .clear
    }

    private func tabDragGesture(for tab: TabItem) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("TabStripSpace"))
            .onChanged { value in
                handleTabDragChanged(tab: tab, translation: value.translation)
            }
            .onEnded { _ in
                handleTabDragEnded(tab: tab)
            }
    }

    private func handleTabDragChanged(tab: TabItem, translation: CGSize) {
        if draggingTabID == nil {
            draggingTabID = tab.id
            settledTabID = nil
            settledOffsetX = 0
            frozenTabFrames = tabFrames
            let idx = group.tabs.firstIndex(where: { $0.id == tab.id })
            dragStartIndex = idx
            dragTargetIndex = idx
        }

        dragOffsetX = translation.width

        guard let startIdx = dragStartIndex,
              let startFrame = frozenTabFrames[tab.id] else {
            return
        }

        let draggedMinX = startFrame.minX + translation.width
        let draggedMaxX = startFrame.maxX + translation.width
        var newTarget = startIdx

        if translation.width > 0 {
            for idx in (startIdx + 1)..<group.tabs.count {
                if let frame = frozenTabFrames[group.tabs[idx].id], draggedMaxX > frame.midX {
                    newTarget = idx
                }
            }
        } else if translation.width < 0 {
            for idx in stride(from: startIdx - 1, through: 0, by: -1) {
                if let frame = frozenTabFrames[group.tabs[idx].id], draggedMinX < frame.midX {
                    newTarget = idx
                }
            }
        }

        if newTarget != dragTargetIndex {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                dragTargetIndex = newTarget
            }
        }
    }

    private func handleTabDragEnded(tab: TabItem) {
        guard let startIdx = dragStartIndex,
              let targetIdx = dragTargetIndex else {
            draggingTabID = nil
            dragOffsetX = 0
            return
        }

        let remainingOffset: CGFloat = {
            guard let startFrame = frozenTabFrames[tab.id],
                  group.tabs.indices.contains(targetIdx),
                  let targetFrame = frozenTabFrames[group.tabs[targetIdx].id] else {
                return 0
            }
            let expectedCenter: CGFloat
            if targetIdx > startIdx {
                expectedCenter = targetFrame.maxX - startFrame.width / 2
            } else if targetIdx < startIdx {
                expectedCenter = targetFrame.minX + startFrame.width / 2
            } else {
                expectedCenter = startFrame.midX
            }
            return (startFrame.midX + dragOffsetX) - expectedCenter
        }()

        var noAnim = Transaction()
        noAnim.disablesAnimations = true
        withTransaction(noAnim) {
            if targetIdx != startIdx {
                group.moveTab(fromIndex: startIdx, toIndex: targetIdx)
            }
            draggingTabID = nil
            dragStartIndex = nil
            dragTargetIndex = nil
            dragOffsetX = 0
            settledTabID = tab.id
            settledOffsetX = remainingOffset
        }

        withAnimation(.spring(response: 0.18, dampingFraction: 0.86)) {
            settledOffsetX = 0
        }

        let settledID = tab.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            if settledTabID == settledID {
                settledTabID = nil
            }
        }
    }

    // MARK: - Controls

    private var trafficLightControls: some View {
        HStack(spacing: 6) {
            Button {
                manager.disbandGroup(id: group.id)
            } label: {
                ZStack {
                    Circle()
                        .fill(Color(red: 1.0, green: 0.37, blue: 0.34))
                        .frame(width: 12, height: 12)
                    if isHoveringTrafficLights {
                        Image(systemName: "xmark")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(Color.black.opacity(0.65))
                    }
                }
            }
            .buttonStyle(.plain)
            .help("关闭标签组")

            Button {
                manager.minimizeGroup(id: group.id)
            } label: {
                ZStack {
                    Circle()
                        .fill(Color(red: 1.0, green: 0.74, blue: 0.18))
                        .frame(width: 12, height: 12)
                    if isHoveringTrafficLights {
                        Image(systemName: "minus")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(Color.black.opacity(0.65))
                    }
                }
            }
            .buttonStyle(.plain)
            .help("最小化")
        }
        .onHover { hovering in
            isHoveringTrafficLights = hovering
        }
    }

    private var pinButton: some View {
        Button {
            manager.togglePin(for: group)
        } label: {
            Image(systemName: group.isPinnedOnTop ? "pin.fill" : "pin")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(group.isPinnedOnTop ? Color.accentColor : .secondary)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(group.isPinnedOnTop ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.07))
                )
        }
        .buttonStyle(.plain)
        .help(group.isPinnedOnTop ? "取消置顶" : "置顶")
    }

    private var addButton: some View {
        Button {
            showWindowPicker.toggle()
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 11.5, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.07)))
        }
        .buttonStyle(.plain)
        .help("添加窗口 (⌥⌘T)")
        .popover(isPresented: $showWindowPicker, arrowEdge: .bottom) {
            WindowPickerPopover(group: group, manager: manager, isPresented: $showWindowPicker)
        }
    }

    private var newGroupButton: some View {
        Button {
            _ = manager.createGroup()
        } label: {
            Image(systemName: "macwindow.badge.plus")
                .font(.system(size: 11.5, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.07)))
        }
        .buttonStyle(.plain)
        .help("新建标签组窗口 (⌥⌘N)")
    }

    private var groupMenuButton: some View {
        Menu {
            Section(group.name) {
                Button("新建标签组 (⌥⌘N)") {
                    _ = manager.createGroup()
                }
                Button("重命名…") {
                    renameDraft = group.name
                    isRenamingGroup = true
                }
            }

            Divider()

            Button(manager.updateMenuTitle) {
                Task {
                    await manager.checkForUpdates(interactive: true)
                }
            }
            .disabled(manager.isCheckingUpdate)

            Divider()

            Button("解散标签组", role: .destructive) {
                manager.disbandGroup(id: group.id)
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11.5, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.07)))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .popover(isPresented: $isRenamingGroup, arrowEdge: .bottom) {
            VStack(spacing: 10) {
                Text("重命名标签组")
                    .font(.headline)
                TextField("标签组名称", text: $renameDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { commitRename() }
                HStack {
                    Button("取消") { isRenamingGroup = false }
                    Spacer()
                    Button("确定") { commitRename() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(12)
            .frame(width: 230)
        }
    }

    private func commitRename() {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            group.name = trimmed
        }
        isRenamingGroup = false
    }
}

struct VisualEffectSurface: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let cornerRadius: CGFloat
    var topCornersOnly: Bool = false

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.masksToBounds = true
        if topCornersOnly {
            view.layer?.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.layer?.cornerRadius = cornerRadius
        nsView.layer?.maskedCorners = topCornersOnly
            ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
    }
}

struct TopRoundedShape: InsettableShape {
    var radius: CGFloat
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> TopRoundedShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let cr = max(0, radius - insetAmount)
        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.maxY))
        path.addLine(to: CGPoint(x: r.minX, y: r.minY + cr))
        path.addArc(center: CGPoint(x: r.minX + cr, y: r.minY + cr), radius: cr, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.addLine(to: CGPoint(x: r.maxX - cr, y: r.minY))
        path.addArc(center: CGPoint(x: r.maxX - cr, y: r.minY + cr), radius: cr, startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        path.closeSubpath()
        return path
    }
}

private struct TabPillLabelView: View {
    @ObservedObject var tab: TabItem
    let isActive: Bool
    let isHovered: Bool
    let onDetach: () -> Void

    var body: some View {
        if let icon = tab.icon {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 15, height: 15)
        } else {
            Image(systemName: "macwindow")
                .font(.system(size: 11))
        }

        Text(tab.displayTitle)
            .font(.system(size: 11.5, weight: isActive ? .semibold : .regular))
            .lineLimit(1)
            .frame(maxWidth: 160, alignment: .leading)

        if let badge = tab.badgeLabel, !badge.isEmpty {
            Text(badge)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 4.5)
                .frame(minWidth: 15, minHeight: 15)
                .background(Capsule().fill(Color(red: 1.0, green: 0.23, blue: 0.19)))
        }

        if isHovered || isActive {
            Button(action: onDetach) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 15, height: 15)
                    .background(Circle().fill(Color.primary.opacity(isHovered ? 0.12 : 0.0)))
            }
            .buttonStyle(.plain)
            .help("移出标签组")
        }
    }
}

private struct TabFramesPreferenceKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct WindowDragArea: NSViewRepresentable {
    var onDragSession: (PanelDragPhase) -> Void
    var onDoubleClick: () -> Void = {}

    func makeNSView(context: Context) -> DragNSView {
        let view = DragNSView()
        view.onDragSession = onDragSession
        view.onDoubleClick = onDoubleClick
        return view
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {
        nsView.onDragSession = onDragSession
        nsView.onDoubleClick = onDoubleClick
    }

    final class DragNSView: NSView {
        var onDragSession: ((PanelDragPhase) -> Void)?
        var onDoubleClick: (() -> Void)?
        private var dragStartMouseLocation: NSPoint?
        private var isDoubleClickEvent = false

        override var mouseDownCanMoveWindow: Bool { false }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                isDoubleClickEvent = true
                onDoubleClick?()
                return
            }
            isDoubleClickEvent = false
            dragStartMouseLocation = NSEvent.mouseLocation
            NSCursor.closedHand.push()
            onDragSession?(.began)
        }

        override func mouseDragged(with event: NSEvent) {
            guard !isDoubleClickEvent, let start = dragStartMouseLocation else { return }
            let current = NSEvent.mouseLocation
            let delta = CGSize(width: current.x - start.x, height: current.y - start.y)
            onDragSession?(.changed(delta))
        }

        override func mouseUp(with event: NSEvent) {
            if isDoubleClickEvent {
                isDoubleClickEvent = false
                return
            }
            NSCursor.pop()
            guard let start = dragStartMouseLocation else {
                onDragSession?(.ended(nil))
                return
            }
            dragStartMouseLocation = nil
            let current = NSEvent.mouseLocation
            let delta = CGSize(width: current.x - start.x, height: current.y - start.y)
            onDragSession?(.ended(delta))
        }
    }
}
