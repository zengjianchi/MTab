import CoreGraphics
import Foundation

/// Controls how background (inactive) tabs are handled when switching tabs.
public enum BackdropMode: String, CaseIterable, Codable, Identifiable {
    /// Parks inactive windows at an outer screen corner (0ms, zero animation, works per-window even in same PID).
    case cornerHide
    /// Uses instant app.hide() across apps or Dock minimize when needed.
    case minimizeInactive
    /// Keeps all tabs at the same anchor behind a solid/vibrant backdrop panel covering the largest tab bounds.
    case backdrop
    /// Stack windows at the same anchor with zero hiding (best when all tabs share the same size).
    case stackOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .cornerHide: return "角落瞬藏（0动画推荐）"
        case .minimizeInactive: return "应用隐藏 / 最小化"
        case .backdrop: return "包框遮罩（不移动窗口）"
        case .stackOnly: return "仅同位叠放"
        }
    }
}

/// An independent multi-tab group hosting one or more external windows.
@MainActor
public final class TabGroup: Identifiable, ObservableObject {
    public let id: UUID
    @Published public var name: String
    @Published public var tabs: [TabItem] = []
    @Published public var activeTabID: UUID?
    @Published public var backdropMode: BackdropMode
    @Published public var isDropHighlighted: Bool = false
    @Published public var isPinnedOnTop: Bool = false
    @Published public var isMinimized: Bool = false

    /// Top-left anchor in AX/CG coordinates (screen origin top-left) where managed windows align.
    /// When the group is empty, this corresponds to where the empty drop-zone sits.
    public var windowAnchorAX: CGPoint

    public init(
        id: UUID = UUID(),
        name: String,
        windowAnchorAX: CGPoint = CGPoint(x: 220, y: 140),
        backdropMode: BackdropMode = .cornerHide
    ) {
        self.id = id
        self.name = name
        self.windowAnchorAX = windowAnchorAX
        self.backdropMode = backdropMode
    }

    public var activeTab: TabItem? {
        guard let activeTabID else { return tabs.first }
        return tabs.first(where: { $0.id == activeTabID }) ?? tabs.first
    }

    public var activeIndex: Int? {
        guard let activeTab else { return nil }
        return tabs.firstIndex(where: { $0.id == activeTab.id })
    }

    /// Maximum width and height across all tabs in this group.
    public var maxTabSize: CGSize {
        tabs.reduce(CGSize(width: 480, height: 320)) { partial, tab in
            CGSize(
                width: max(partial.width, tab.size.width),
                height: max(partial.height, tab.size.height)
            )
        }
    }

    @discardableResult
    public func addTab(_ item: TabItem, activate: Bool = true) -> Bool {
        if let existing = tabs.first(where: { $0.cgWindowID == item.cgWindowID }) {
            if activate {
                activeTabID = existing.id
            }
            return false
        }
        tabs.append(item)
        if activate || activeTabID == nil {
            activeTabID = item.id
        }
        return true
    }

    @discardableResult
    public func removeTab(id: UUID) -> TabItem? {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = tabs.remove(at: index)
        if activeTabID == id {
            if tabs.isEmpty {
                activeTabID = nil
            } else {
                let nextIndex = min(index, tabs.count - 1)
                activeTabID = tabs[nextIndex].id
            }
        }
        return removed
    }

    @discardableResult
    public func removeTab(cgWindowID: CGWindowID) -> TabItem? {
        guard let tab = tabs.first(where: { $0.cgWindowID == cgWindowID }) else { return nil }
        return removeTab(id: tab.id)
    }

    public func moveTab(fromIndex: Int, toIndex: Int) {
        guard fromIndex != toIndex,
              tabs.indices.contains(fromIndex),
              tabs.indices.contains(toIndex) else { return }
        let item = tabs.remove(at: fromIndex)
        tabs.insert(item, at: toIndex)
    }

    @discardableResult
    public func selectNextTab() -> TabItem? {
        guard !tabs.isEmpty else { return nil }
        guard let current = activeIndex else {
            activeTabID = tabs[0].id
            return tabs[0]
        }
        let next = (current + 1) % tabs.count
        activeTabID = tabs[next].id
        return tabs[next]
    }

    @discardableResult
    public func selectPreviousTab() -> TabItem? {
        guard !tabs.isEmpty else { return nil }
        guard let current = activeIndex else {
            activeTabID = tabs[0].id
            return tabs[0]
        }
        let prev = (current - 1 + tabs.count) % tabs.count
        activeTabID = tabs[prev].id
        return tabs[prev]
    }

    @discardableResult
    public func selectTab(at index: Int) -> TabItem? {
        guard tabs.indices.contains(index) else { return nil }
        let target = tabs[index]
        activeTabID = target.id
        return target
    }

    public func contains(cgWindowID: CGWindowID) -> Bool {
        tabs.contains(where: { $0.cgWindowID == cgWindowID })
    }
}
