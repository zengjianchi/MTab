import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

@_silgen_name("_AXUIElementGetWindow")
public func MTabAXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

public enum AccessibilityService {
    /// Checks whether the process currently holds Accessibility permissions.
    public static func isTrusted(prompt: Bool = false) -> Bool {
        if prompt {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        }
        return AXIsProcessTrusted()
    }

    /// Opens System Settings directly to the Accessibility privacy pane.
    public static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    public static func windowID(for element: AXUIElement) -> CGWindowID? {
        var wid: CGWindowID = 0
        let err = MTabAXUIElementGetWindow(element, &wid)
        guard err == .success, wid != 0 else { return nil }
        return wid
    }

    public static func position(of element: AXUIElement) -> CGPoint? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &value)
        guard err == .success, let raw = value, CFGetTypeID(raw) == AXValueGetTypeID() else {
            return nil
        }
        var point = CGPoint.zero
        guard AXValueGetValue(raw as! AXValue, .cgPoint, &point) else { return nil }
        return point
    }

    public static func size(of element: AXUIElement) -> CGSize? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &value)
        guard err == .success, let raw = value, CFGetTypeID(raw) == AXValueGetTypeID() else {
            return nil
        }
        var size = CGSize.zero
        guard AXValueGetValue(raw as! AXValue, .cgSize, &size) else { return nil }
        return size
    }

    public static func bounds(of element: AXUIElement) -> CGRect? {
        guard let pos = position(of: element), let sz = size(of: element) else { return nil }
        return CGRect(origin: pos, size: sz)
    }

    @discardableResult
    public static func setPosition(_ point: CGPoint, of element: AXUIElement) -> Bool {
        var mutable = point
        guard let axVal = AXValueCreate(.cgPoint, &mutable) else { return false }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, axVal) == .success
    }

    @discardableResult
    public static func setSize(_ size: CGSize, of element: AXUIElement) -> Bool {
        var mutable = size
        guard let axVal = AXValueCreate(.cgSize, &mutable) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, axVal) == .success
    }

    public static func title(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &value)
        guard err == .success, let str = value as? String else { return nil }
        return str
    }

    public static func role(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value)
        guard err == .success, let str = value as? String else { return nil }
        return str
    }

    public static func subrole(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &value)
        guard err == .success, let str = value as? String else { return nil }
        return str
    }

    public static func isMinimized(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &value)
        guard err == .success, let num = value as? NSNumber else { return false }
        return num.boolValue
    }

    @discardableResult
    public static func setMinimized(_ minimized: Bool, of element: AXUIElement) -> Bool {
        AXUIElementSetAttributeValue(
            element,
            kAXMinimizedAttribute as CFString,
            minimized ? kCFBooleanTrue : kCFBooleanFalse
        ) == .success
    }

    public static func isFullscreen(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, "AXFullScreen" as CFString, &value)
        guard err == .success, let num = value as? NSNumber else { return false }
        return num.boolValue
    }

    /// Brings the exact `AXUIElement` window (even among multiple windows of the same PID) to front and focuses it.
    /// Returns `true` if the window had to be unminimized first.
    @discardableResult
    public static func focusWindow(_ element: AXUIElement, pid: pid_t) -> Bool {
        let wasMinimized = isMinimized(element)
        if wasMinimized {
            setMinimized(false, of: element)
        }
        raiseAndActivate(element, pid: pid)
        return wasMinimized
    }

    public static func raiseAndActivate(_ element: AXUIElement, pid: pid_t) {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, element)
        AXUIElementSetAttributeValue(appElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)

        if let app = NSRunningApplication(processIdentifier: pid) {
            NSApp.yieldActivation(to: app)
            app.activate()
        }
    }

    /// Returns all AX window elements owned by `pid`.
    public static func windows(for pid: pid_t) -> [AXUIElement] {
        let appElement = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value)
        guard err == .success, let list = value as? [AXUIElement] else {
            return []
        }
        return list
    }

    /// Finds the AXUIElement matching a specific `CGWindowID` within `pid`.
    public static func axWindow(for cgWindowID: CGWindowID, pid: pid_t) -> AXUIElement? {
        let candidates = windows(for: pid)
        for axWin in candidates {
            if windowID(for: axWin) == cgWindowID {
                return axWin
            }
        }
        return nil
    }

    /// Returns the frontmost application's currently focused window `(cgWindowID, pid, axElement)`.
    public static func focusedWindow() -> (cgWindowID: CGWindowID, pid: pid_t, element: AXUIElement)? {
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return nil }
        let pid = frontApp.processIdentifier
        let appElement = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        var err = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &value)
        if err != .success || value == nil {
            err = AXUIElementCopyAttributeValue(appElement, kAXMainWindowAttribute as CFString, &value)
        }
        guard err == .success, let raw = value else { return nil }
        let axWin = raw as! AXUIElement
        guard let wid = windowID(for: axWin) else { return nil }
        return (wid, pid, axWin)
    }
}

/// Observes move/resize/title/destroy events on a single external `AXUIElement`.
public final class WindowAXObserver {
    public enum Event {
        case moved(CGWindowID)
        case resized(CGWindowID)
        case titleChanged(CGWindowID)
        case destroyed(CGWindowID)
    }

    private var observer: AXObserver?
    private let cgWindowID: CGWindowID
    private let element: AXUIElement
    private let callback: @Sendable (Event) -> Void

    public init?(pid: pid_t, cgWindowID: CGWindowID, element: AXUIElement, onEvent: @escaping @Sendable (Event) -> Void) {
        self.cgWindowID = cgWindowID
        self.element = element
        self.callback = onEvent

        var created: AXObserver?
        let result = AXObserverCreate(pid, { _, _, notification, refcon in
            guard let refcon else { return }
            let box = Unmanaged<WindowAXObserver>.fromOpaque(refcon).takeUnretainedValue()
            let notif = notification as String
            switch notif {
            case kAXMovedNotification:
                box.callback(.moved(box.cgWindowID))
            case kAXResizedNotification:
                box.callback(.resized(box.cgWindowID))
            case kAXTitleChangedNotification:
                box.callback(.titleChanged(box.cgWindowID))
            case kAXUIElementDestroyedNotification:
                box.callback(.destroyed(box.cgWindowID))
            default:
                break
            }
        }, &created)

        guard result == .success, let obs = created else { return nil }
        self.observer = obs

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let notifications = [
            kAXMovedNotification as CFString,
            kAXResizedNotification as CFString,
            kAXTitleChangedNotification as CFString,
            kAXUIElementDestroyedNotification as CFString
        ]
        for notif in notifications {
            AXObserverAddNotification(obs, element, notif, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
    }

    deinit {
        if let obs = observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        }
    }
}
