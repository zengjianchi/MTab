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

    @State private var showWindowPicker = false
    @State private var hoveredTabID: UUID?
    @State private var draggingTabID: UUID?
    @State private var dragStartCenterX: CGFloat?
    @State private var dragCurrentTranslation: CGSize = .zero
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
                .overlay(WindowDragArea(onDragSession: onDragSession))

                pinButton
                addButton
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
                    Text(group.isDropHighlighted ? "松手即可并入「\(group.name)」" : "拖窗口到这里，或按住 ⌘ 把任意两个窗口拖到一起直接建组")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(group.isDropHighlighted ? Color.accentColor : .primary)

                    Text("⌃Tab / ⌃1~9 切标签  ·  ⌥⌘T 收当前窗  ·  ⌥⌘N 新标签组")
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
            WindowDragArea(onDragSession: onDragSession)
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
                    WindowDragArea(onDragSession: onDragSession)
                }
                .frame(width: 24, height: 36)
                .contentShape(Rectangle())
                .help("按住拖动整组窗口")

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        tabPillsRow
                        WindowDragArea(onDragSession: onDragSession)
                            .frame(minWidth: 16, maxWidth: .infinity, maxHeight: .infinity)
                            .help("按住空白处也可拖动整组窗口")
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
                    tabFrames = frames
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

                Divider()
                    .frame(height: 18)

                HStack(spacing: 4) {
                    pinButton
                    addButton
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
                    Text("松手添加到「\(group.name)」")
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
        let willDetachOnDrop = isDragging && abs(dragCurrentTranslation.height) > 48
        let dragOffsetX = computeDragOffsetX(for: tab, isDragging: isDragging)
        let dragOffsetY: CGFloat = isDragging ? min(max(dragCurrentTranslation.height * 0.25, -14), 14) : 0
        let fillColor = pillFillColor(isActive: isActive, isHovered: isHovered, isDragging: isDragging, willDetach: willDetachOnDrop)
        let borderColor = pillBorderColor(isActive: isActive, isDragging: isDragging, willDetach: willDetachOnDrop)

        return HStack(spacing: 6) {
            tabPillContent(tab: tab, isActive: isActive, isHovered: isHovered)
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
        .scaleEffect(isDragging ? 1.04 : 1.0)
        .shadow(
            color: Color.black.opacity(isDragging ? 0.18 : 0),
            radius: isDragging ? 6 : 0,
            x: 0,
            y: isDragging ? 2 : 0
        )
        .offset(x: dragOffsetX, y: dragOffsetY)
        .zIndex(isDragging ? 20 : (isActive ? 2 : 1))
        .animation(isDragging ? nil : .spring(response: 0.24, dampingFraction: 0.84), value: group.tabs.map(\.id))
        .animation(.spring(response: 0.2, dampingFraction: 0.85), value: isDragging)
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
    private func tabPillContent(tab: TabItem, isActive: Bool, isHovered: Bool) -> some View {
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

        if isHovered || isActive {
            Button {
                manager.detachTab(id: tab.id, from: group)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 15, height: 15)
                    .background(Circle().fill(Color.primary.opacity(isHovered ? 0.12 : 0.0)))
            }
            .buttonStyle(.plain)
            .help("移出标签组（不关闭原窗口）")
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
            manager.addWindow(cgWindowID: tab.cgWindowID, pid: tab.pid, to: newGroup, activate: true)
        }
    }

    private func computeDragOffsetX(for tab: TabItem, isDragging: Bool) -> CGFloat {
        guard isDragging,
              let startCenter = dragStartCenterX,
              let currentFrame = tabFrames[tab.id] else {
            return 0
        }
        return (startCenter + dragCurrentTranslation.width) - currentFrame.midX
    }

    private func pillFillColor(isActive: Bool, isHovered: Bool, isDragging: Bool, willDetach: Bool) -> Color {
        if willDetach { return Color.orange.opacity(0.24) }
        if isDragging { return Color.accentColor.opacity(0.30) }
        if isActive { return Color.accentColor.opacity(0.22) }
        if isHovered { return Color.primary.opacity(0.08) }
        return Color.primary.opacity(0.03)
    }

    private func pillBorderColor(isActive: Bool, isDragging: Bool, willDetach: Bool) -> Color {
        if willDetach { return Color.orange.opacity(0.75) }
        if isActive || isDragging { return Color.accentColor.opacity(0.55) }
        return .clear
    }

    private func tabDragGesture(for tab: TabItem) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("TabStripSpace"))
            .onChanged { value in
                handleTabDragChanged(tab: tab, translation: value.translation)
            }
            .onEnded { value in
                let shouldDetach = abs(value.translation.height) > 48
                withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                    draggingTabID = nil
                    dragStartCenterX = nil
                    dragCurrentTranslation = .zero
                }
                if shouldDetach {
                    manager.detachTab(id: tab.id, from: group)
                }
            }
    }

    private func handleTabDragChanged(tab: TabItem, translation: CGSize) {
        if draggingTabID == nil {
            draggingTabID = tab.id
            dragStartCenterX = tabFrames[tab.id]?.midX
        }
        dragCurrentTranslation = translation

        guard let startCenter = dragStartCenterX,
              let currentIdx = group.tabs.firstIndex(where: { $0.id == tab.id }) else {
            return
        }

        let draggedCenterX = startCenter + translation.width

        if currentIdx + 1 < group.tabs.count {
            let nextTab = group.tabs[currentIdx + 1]
            if let nextFrame = tabFrames[nextTab.id], draggedCenterX > nextFrame.midX {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                    group.moveTab(fromIndex: currentIdx, toIndex: currentIdx + 1)
                }
                return
            }
        }

        if currentIdx - 1 >= 0 {
            let prevTab = group.tabs[currentIdx - 1]
            if let prevFrame = tabFrames[prevTab.id], draggedCenterX < prevFrame.midX {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                    group.moveTab(fromIndex: currentIdx, toIndex: currentIdx - 1)
                }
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
            .help(group.tabs.isEmpty ? "关闭此标签组" : "关闭此标签组（放回所有窗口，不退出原软件）")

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
            .help("最小化此标签组到程序坞")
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
        .help(group.isPinnedOnTop ? "已开启总是置顶（点击取消置顶）" : "总是置顶（当前为普通窗口层级）")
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
        .help("选择窗口添加到此标签组 (⌥⌘T)")
        .popover(isPresented: $showWindowPicker, arrowEdge: .bottom) {
            WindowPickerPopover(group: group, manager: manager, isPresented: $showWindowPicker)
        }
    }

    private var groupMenuButton: some View {
        Menu {
            Section("标签组：\(group.name)") {
                Button("新建标签组 (⌥⌘N)") {
                    _ = manager.createGroup()
                }
                Button("重命名此标签组…") {
                    renameDraft = group.name
                    isRenamingGroup = true
                }
            }

            Section("多尺寸窗口处理模式") {
                ForEach(BackdropMode.allCases) { mode in
                    Button {
                        manager.setBackdropMode(mode, for: group)
                    } label: {
                        if group.backdropMode == mode {
                            Label(mode.displayName, systemImage: "checkmark")
                        } else {
                            Text(mode.displayName)
                        }
                    }
                }
            }

            Divider()

            Button("解散此标签组（放回所有窗口）", role: .destructive) {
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
        .help("标签组选项")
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

private struct TabFramesPreferenceKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct WindowDragArea: NSViewRepresentable {
    var onDragSession: (PanelDragPhase) -> Void

    func makeNSView(context: Context) -> DragNSView {
        let view = DragNSView()
        view.onDragSession = onDragSession
        return view
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {
        nsView.onDragSession = onDragSession
    }

    final class DragNSView: NSView {
        var onDragSession: ((PanelDragPhase) -> Void)?
        private var dragStartMouseLocation: NSPoint?

        override var mouseDownCanMoveWindow: Bool { false }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            dragStartMouseLocation = NSEvent.mouseLocation
            NSCursor.closedHand.push()
            onDragSession?(.began)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = dragStartMouseLocation else { return }
            let current = NSEvent.mouseLocation
            let delta = CGSize(width: current.x - start.x, height: current.y - start.y)
            onDragSession?(.changed(delta))
        }

        override func mouseUp(with event: NSEvent) {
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
