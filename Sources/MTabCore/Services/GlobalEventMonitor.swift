import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation

@MainActor
public protocol GlobalEventMonitorDelegate: AnyObject {
    /// Returns true if `Ctrl+Tab` / `Ctrl+1..9` should be intercepted and handled as tab switching.
    func shouldInterceptControlTab() -> Bool
    func handleControlTab(reverse: Bool)
    func handleControlNumberTab(index: Int)
    func handleCaptureActiveWindowShortcut()
    func handleNewGroupShortcut()

    func handleExternalWindowDragUpdate(cgWindowID: CGWindowID, pid: pid_t, boundsAX: CGRect, cursorAX: CGPoint, isCommandHeld: Bool)
    func handleExternalWindowDragEnd(cgWindowID: CGWindowID, pid: pid_t, boundsAX: CGRect, cursorAX: CGPoint, isCommandHeld: Bool)
    func handleExternalWindowDragCancelled()
    func handleExternalMouseUp(pid: pid_t)
    /// Returns true if the double-click on an active window's titlebar was handled (e.g. un-maximizing inside MTab).
    func handleActiveWindowTitlebarDoubleClick(cgWindowID: CGWindowID, cursorAX: CGPoint) -> Bool
}

/// Monitors global keyboard shortcuts (`Ctrl+Tab`, `⌥⌘T`, `⌥⌘N`) and external window drags via `CGEventTap`.
@MainActor
public final class GlobalEventMonitor {
    public weak var delegate: GlobalEventMonitorDelegate?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private struct DragCandidate {
        let cgWindowID: CGWindowID
        let pid: pid_t
        let initialBoundsAX: CGRect
        var hasMovedEnough: Bool
    }

    private var dragCandidate: DragCandidate?
    private var lastDragPollTime: CFTimeInterval = 0
    private let dragPollInterval: CFTimeInterval = 0.03

    public init() {}

    deinit {
        // Note: stop() should be called on MainActor before deallocation.
    }

    public var isRunning: Bool {
        eventTap != nil
    }

    @discardableResult
    public func start() -> Bool {
        if eventTap != nil { return true }
        guard AccessibilityService.isTrusted(prompt: false) else { return false }

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon else {
                    return Unmanaged.passUnretained(event)
                }
                let monitor = Unmanaged<GlobalEventMonitor>.fromOpaque(refcon).takeUnretainedValue()
                return MainActor.assumeIsolated {
                    monitor.processEvent(proxy: proxy, type: type, event: event)
                }
            },
            userInfo: refcon
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        return true
    }

    public func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        dragCandidate = nil
    }

    private func processEvent(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        switch type {
        case .keyDown:
            if handleKeyDown(event) {
                return nil
            }
            return Unmanaged.passUnretained(event)

        case .leftMouseDown:
            if handleLeftMouseDown(event) {
                return nil
            }
            return Unmanaged.passUnretained(event)

        case .leftMouseDragged:
            handleLeftMouseDragged(event)
            return Unmanaged.passUnretained(event)

        case .leftMouseUp:
            handleLeftMouseUp(event)
            return Unmanaged.passUnretained(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func handleKeyDown(_ event: CGEvent) -> Bool {
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags

        // Control + Tab / Control + Shift + Tab
        if keyCode == kVK_Tab,
           flags.contains(.maskControl),
           !flags.contains(.maskCommand),
           !flags.contains(.maskAlternate) {
            guard let delegate, delegate.shouldInterceptControlTab() else {
                return false
            }
            let reverse = flags.contains(.maskShift)
            delegate.handleControlTab(reverse: reverse)
            return true
        }

        // Control + 1...9 -> Jump directly to tab 1...9 when focused inside an MTab group
        if flags.contains(.maskControl),
           !flags.contains(.maskCommand),
           !flags.contains(.maskAlternate),
           !flags.contains(.maskShift),
           let tabIndex = Self.controlNumberTabIndex(for: keyCode) {
            guard let delegate, delegate.shouldInterceptControlTab() else {
                return false
            }
            delegate.handleControlNumberTab(index: tabIndex)
            return true
        }

        // Option + Command + T -> Capture current active external window into active group
        if keyCode == kVK_ANSI_T,
           flags.contains(.maskAlternate),
           flags.contains(.maskCommand),
           !flags.contains(.maskControl),
           !flags.contains(.maskShift) {
            delegate?.handleCaptureActiveWindowShortcut()
            return true
        }

        // Option + Command + N -> Create a new tab group
        if keyCode == kVK_ANSI_N,
           flags.contains(.maskAlternate),
           flags.contains(.maskCommand),
           !flags.contains(.maskControl),
           !flags.contains(.maskShift) {
            delegate?.handleNewGroupShortcut()
            return true
        }

        return false
    }

    @discardableResult
    private func handleLeftMouseDown(_ event: CGEvent) -> Bool {
        dragCandidate = nil
        let cursorAX = event.location
        let cocoaPt = ScreenGeometry.cocoaPoint(fromAXPoint: cursorAX)

        // Only skip clicks that hit an interactive MTab window (not click-through backdrop/overlay panels)
        // when MTab is actually the topmost window under the cursor.
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let hitInteractiveMTab = NSApp.windows.contains {
            $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(cocoaPt)
        }
        if hitInteractiveMTab, WindowDiscoveryService.topmostWindowPID(atAXPoint: cursorAX) == selfPID {
            return false
        }

        if let hit = WindowDiscoveryService.topmostExternalWindow(atAXPoint: cursorAX) {
            if event.getIntegerValueField(.mouseEventClickState) == 2,
               let delegate,
               delegate.handleActiveWindowTitlebarDoubleClick(cgWindowID: hit.cgWindowID, cursorAX: cursorAX) {
                return true
            }
            dragCandidate = DragCandidate(
                cgWindowID: hit.cgWindowID,
                pid: hit.pid,
                initialBoundsAX: hit.boundsAX,
                hasMovedEnough: false
            )
            lastDragPollTime = CACurrentMediaTime()
        }
        return false
    }

    private func handleLeftMouseDragged(_ event: CGEvent) {
        guard var candidate = dragCandidate else { return }
        let now = CACurrentMediaTime()
        guard now - lastDragPollTime >= dragPollInterval else { return }
        lastDragPollTime = now

        guard let currentBounds = WindowDiscoveryService.cgBounds(for: candidate.cgWindowID) else {
            return
        }

        let dx = currentBounds.origin.x - candidate.initialBoundsAX.origin.x
        let dy = currentBounds.origin.y - candidate.initialBoundsAX.origin.y
        if !candidate.hasMovedEnough && hypot(dx, dy) > 8 {
            candidate.hasMovedEnough = true
            dragCandidate = candidate
        }

        if candidate.hasMovedEnough {
            delegate?.handleExternalWindowDragUpdate(
                cgWindowID: candidate.cgWindowID,
                pid: candidate.pid,
                boundsAX: currentBounds,
                cursorAX: event.location,
                isCommandHeld: event.flags.contains(.maskCommand)
            )
        }
    }

    private func handleLeftMouseUp(_ event: CGEvent) {
        guard let candidate = dragCandidate else { return }
        defer { dragCandidate = nil }

        guard let currentBounds = WindowDiscoveryService.cgBounds(for: candidate.cgWindowID) else {
            if candidate.hasMovedEnough {
                delegate?.handleExternalWindowDragCancelled()
            }
            return
        }

        let dx = currentBounds.origin.x - candidate.initialBoundsAX.origin.x
        let dy = currentBounds.origin.y - candidate.initialBoundsAX.origin.y
        let movedEnough = candidate.hasMovedEnough || hypot(dx, dy) > 8

        if movedEnough {
            delegate?.handleExternalWindowDragEnd(
                cgWindowID: candidate.cgWindowID,
                pid: candidate.pid,
                boundsAX: currentBounds,
                cursorAX: event.location,
                isCommandHeld: event.flags.contains(.maskCommand)
            )
        } else {
            if candidate.hasMovedEnough {
                delegate?.handleExternalWindowDragCancelled()
            }
            delegate?.handleExternalMouseUp(pid: candidate.pid)
        }
    }

    private static func controlNumberTabIndex(for keyCode: Int) -> Int? {
        switch keyCode {
        case kVK_ANSI_1: return 0
        case kVK_ANSI_2: return 1
        case kVK_ANSI_3: return 2
        case kVK_ANSI_4: return 3
        case kVK_ANSI_5: return 4
        case kVK_ANSI_6: return 5
        case kVK_ANSI_7: return 6
        case kVK_ANSI_8: return 7
        case kVK_ANSI_9: return 8
        default: return nil
        }
    }
}
