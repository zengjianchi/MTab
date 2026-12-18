import AppKit
import ApplicationServices
import Foundation

/// Reads application badge labels (e.g., WeChat/QQ/DingTalk red unread counts) from macOS Dock via Accessibility.
public enum DockBadgeService {
    public struct Snapshot {
        public let byBundleURL: [URL: String]
        public let byTitle: [String: String]

        public func badge(forAppURL bundleURL: URL?, appName: String) -> String? {
            if let url = bundleURL?.standardizedFileURL, let val = byBundleURL[url] {
                return val
            }
            return byTitle[appName]
        }
    }

    @MainActor
    public static func fetchBadges() -> Snapshot {
        guard AccessibilityService.isTrusted(prompt: false),
              let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return Snapshot(byBundleURL: [:], byTitle: [:])
        }

        let dockAX = AXUIElementCreateApplication(dockApp.processIdentifier)
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(dockAX, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else {
            return Snapshot(byBundleURL: [:], byTitle: [:])
        }

        var byURL: [URL: String] = [:]
        var byTitle: [String: String] = [:]

        for child in children {
            var roleRef: CFTypeRef?
            AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &roleRef)
            guard (roleRef as? String) == (kAXListRole as String) else { continue }

            var itemsRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(child, kAXChildrenAttribute as CFString, &itemsRef) == .success,
                  let items = itemsRef as? [AXUIElement] else {
                continue
            }

            for item in items {
                var subroleRef: CFTypeRef?
                AXUIElementCopyAttributeValue(item, kAXSubroleAttribute as CFString, &subroleRef)
                guard (subroleRef as? String) == "AXApplicationDockItem" else { continue }

                var statusRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(item, "AXStatusLabel" as CFString, &statusRef) == .success,
                      let rawBadge = statusRef as? String else {
                    continue
                }
                let badge = rawBadge.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !badge.isEmpty else { continue }

                var urlRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(item, kAXURLAttribute as CFString, &urlRef) == .success,
                   let url = urlRef as? URL {
                    byURL[url.standardizedFileURL] = badge
                }

                var titleRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &titleRef) == .success,
                   let title = titleRef as? String, !title.isEmpty {
                    byTitle[title] = badge
                }
            }
        }

        return Snapshot(byBundleURL: byURL, byTitle: byTitle)
    }
}
