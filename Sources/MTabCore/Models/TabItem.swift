import AppKit
import ApplicationServices
import Foundation

/// A single external window managed inside an MTab group.
@MainActor
public final class TabItem: Identifiable, ObservableObject {
    public let id: UUID
    public let cgWindowID: CGWindowID
    public let pid: pid_t
    public let appName: String
    public let bundleIdentifier: String?
    public let axElement: AXUIElement?

    @Published public var title: String
    @Published public var icon: NSImage?
    /// The window's original size (kept intact when switching tabs).
    @Published public var size: CGSize
    /// Unread badge label mirrored from the app's macOS Dock icon (e.g. "1", "99+").
    @Published public var badgeLabel: String?

    public init(
        id: UUID = UUID(),
        cgWindowID: CGWindowID,
        pid: pid_t,
        appName: String,
        bundleIdentifier: String? = nil,
        axElement: AXUIElement? = nil,
        title: String,
        icon: NSImage? = nil,
        size: CGSize
    ) {
        self.id = id
        self.cgWindowID = cgWindowID
        self.pid = pid
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.axElement = axElement
        self.title = title
        self.icon = icon
        self.size = size
    }

    /// Display label shown on the tab pill.
    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return appName
        }
        if trimmed == appName {
            return appName
        }
        return trimmed
    }
}
