import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Lightweight snapshot of a discoverable external window on screen.
public struct DiscoveredWindow: Identifiable, Hashable {
    public var id: CGWindowID { cgWindowID }
    public let cgWindowID: CGWindowID
    public let pid: pid_t
    public let appName: String
    public let bundleIdentifier: String?
    public let title: String
    public let boundsAX: CGRect
    public let icon: NSImage?

    public func hash(into hasher: inout Hasher) {
        hasher.combine(cgWindowID)
    }

    public static func == (lhs: DiscoveredWindow, rhs: DiscoveredWindow) -> Bool {
        lhs.cgWindowID == rhs.cgWindowID
    }
}

public enum WindowDiscoveryService {
    private static let ignoredBundleIDs: Set<String> = [
        "com.apple.dock",
        "com.apple.WindowManager",
        "com.apple.Spotlight",
        "com.apple.notificationcenterui",
        "com.apple.controlcenter",
        "com.apple.systemuiserver"
    ]

    /// Lists normal layer-0 external windows currently on screen (excluding MTab itself).
    @MainActor
    public static func listExternalWindows(excludingWindowIDs: Set<CGWindowID> = []) -> [DiscoveredWindow] {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }

        // Cache running applications and their AX window lists per PID to minimize IPC overhead.
        var appsByPID: [pid_t: NSRunningApplication] = [:]
        var axWindowsByPID: [pid_t: [AXUIElement]] = [:]
        var results: [DiscoveredWindow] = []

        for info in infoList {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let widNum = info[kCGWindowNumber as String] as? NSNumber,
                  let pidNum = info[kCGWindowOwnerPID as String] as? NSNumber,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }

            let wid = widNum.uint32Value
            let pid = pidNum.int32Value
            if pid == selfPID || excludingWindowIDs.contains(wid) { continue }
            if bounds.width < 120 || bounds.height < 100 { continue }

            let app: NSRunningApplication?
            if let cached = appsByPID[pid] {
                app = cached
            } else {
                let resolved = NSRunningApplication(processIdentifier: pid)
                appsByPID[pid] = resolved
                app = resolved
            }

            if let bundleID = app?.bundleIdentifier, ignoredBundleIDs.contains(bundleID) {
                continue
            }
            if app?.activationPolicy == .prohibited {
                continue
            }

            let axList: [AXUIElement]
            if let cached = axWindowsByPID[pid] {
                axList = cached
            } else {
                let fetched = AccessibilityService.windows(for: pid)
                axWindowsByPID[pid] = fetched
                axList = fetched
            }

            // Ensure there's a controllable AX window corresponding to this CGWindowID.
            let matchedAX = axList.first(where: { AccessibilityService.windowID(for: $0) == wid })
            if let matchedAX {
                if AccessibilityService.isFullscreen(matchedAX) { continue }
                let role = AccessibilityService.role(of: matchedAX)
                if let role, role != (kAXWindowRole as String) { continue }
            } else {
                // Skip non-AX helper overlays unless it clearly has an owner name and substantial size.
                continue
            }

            let axTitle = matchedAX.flatMap { AccessibilityService.title(of: $0) }
            let cgTitle = info[kCGWindowName as String] as? String
            let appName = app?.localizedName ?? (info[kCGWindowOwnerName as String] as? String) ?? "App"
            let title = [axTitle, cgTitle]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty }) ?? appName

            results.append(
                DiscoveredWindow(
                    cgWindowID: wid,
                    pid: pid,
                    appName: appName,
                    bundleIdentifier: app?.bundleIdentifier,
                    title: title,
                    boundsAX: bounds,
                    icon: app?.icon
                )
            )
        }

        return results
    }

    /// Returns the bounds in AX coordinates for a specific `CGWindowID`.
    public static func cgBounds(for cgWindowID: CGWindowID) -> CGRect? {
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionIncludingWindow],
            cgWindowID
        ) as? [[String: Any]],
              let first = infoList.first,
              let boundsDict = first[kCGWindowBounds as String] as? NSDictionary else {
            return nil
        }
        return CGRect(dictionaryRepresentation: boundsDict)
    }

    /// Returns the owning PID of the topmost normal layer-0 window (including MTab itself) at `point`.
    public static func topmostWindowPID(atAXPoint point: CGPoint) -> pid_t? {
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }
        for info in infoList {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let pidNum = info[kCGWindowOwnerPID as String] as? NSNumber,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            if bounds.width < 40 || bounds.height < 24 { continue }
            if bounds.contains(point) {
                return pidNum.int32Value
            }
        }
        return nil
    }

    /// Finds the topmost external normal window containing the given AX-coordinate point,
    /// optionally skipping specific `CGWindowID`s (e.g. the window currently being dragged).
    public static func topmostExternalWindow(
        atAXPoint point: CGPoint,
        excludingWindowIDs: Set<CGWindowID> = []
    ) -> (cgWindowID: CGWindowID, pid: pid_t, boundsAX: CGRect, appName: String)? {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        for info in infoList {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let widNum = info[kCGWindowNumber as String] as? NSNumber,
                  let pidNum = info[kCGWindowOwnerPID as String] as? NSNumber,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            let wid = widNum.uint32Value
            let pid = pidNum.int32Value
            if pid == selfPID || excludingWindowIDs.contains(wid) { continue }
            if bounds.width < 120 || bounds.height < 100 { continue }

            let app = NSRunningApplication(processIdentifier: pid)
            if let bundleID = app?.bundleIdentifier, ignoredBundleIDs.contains(bundleID) {
                continue
            }
            if app?.activationPolicy == .prohibited {
                continue
            }

            if bounds.contains(point) {
                let appName = app?.localizedName ?? (info[kCGWindowOwnerName as String] as? String) ?? "App"
                return (wid, pid, bounds, appName)
            }
        }
        return nil
    }

    /// Builds a `TabItem` from a `CGWindowID` and `pid` if the window is valid and controllable via Accessibility.
    @MainActor
    public static func makeTabItem(cgWindowID: CGWindowID, pid: pid_t) -> TabItem? {
        guard pid != ProcessInfo.processInfo.processIdentifier,
              let axWin = AccessibilityService.axWindow(for: cgWindowID, pid: pid) else {
            return nil
        }
        if AccessibilityService.isFullscreen(axWin) {
            return nil
        }
        let app = NSRunningApplication(processIdentifier: pid)
        let appName = app?.localizedName ?? "App"
        let title = AccessibilityService.title(of: axWin) ?? appName
        let size = AccessibilityService.size(of: axWin)
            ?? cgBounds(for: cgWindowID)?.size
            ?? CGSize(width: 800, height: 600)

        return TabItem(
            cgWindowID: cgWindowID,
            pid: pid,
            appName: appName,
            bundleIdentifier: app?.bundleIdentifier,
            axElement: axWin,
            title: title,
            icon: app?.icon,
            size: size
        )
    }
}
