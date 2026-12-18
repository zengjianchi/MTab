import AppKit
import CoreGraphics

/// Converts between AppKit screen coordinates (bottom-left origin, Y up)
/// and Accessibility / CoreGraphics coordinates (top-left origin of primary screen, Y down).
public enum ScreenGeometry {
    public static let tabBarHeight: CGFloat = 38
    public static let containerBezel: CGFloat = 5
    public static let emptyCardSize = CGSize(width: 480, height: 124)
    public static let minTabBarWidth: CGFloat = 340
    public static let tabBarGap: CGFloat = 0

    /// Height of the primary display (the screen at Cocoa origin (0, 0)).
    public static var primaryScreenHeight: CGFloat {
        if let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero }) {
            return primary.frame.height
        }
        return NSScreen.screens.first?.frame.height ?? 900
    }

    /// Converts an AX/CG top-left rectangle to an AppKit `NSRect`.
    public static func cocoaRect(fromAXRect axRect: CGRect, primaryHeight: CGFloat? = nil) -> NSRect {
        let h = primaryHeight ?? primaryScreenHeight
        let cocoaY = h - (axRect.origin.y + axRect.size.height)
        return NSRect(x: axRect.origin.x, y: cocoaY, width: axRect.size.width, height: axRect.size.height)
    }

    /// Converts an AppKit `NSRect` to an AX/CG top-left rectangle.
    public static func axRect(fromCocoaRect cocoaRect: NSRect, primaryHeight: CGFloat? = nil) -> CGRect {
        let h = primaryHeight ?? primaryScreenHeight
        let axY = h - (cocoaRect.origin.y + cocoaRect.size.height)
        return CGRect(x: cocoaRect.origin.x, y: axY, width: cocoaRect.size.width, height: cocoaRect.size.height)
    }

    /// Converts an AppKit `NSPoint` to an AX/CG top-left `CGPoint`.
    public static func axPoint(fromCocoaPoint point: NSPoint, primaryHeight: CGFloat? = nil) -> CGPoint {
        let h = primaryHeight ?? primaryScreenHeight
        return CGPoint(x: point.x, y: h - point.y)
    }

    /// Converts an AX/CG top-left `CGPoint` to an AppKit `NSPoint`.
    public static func cocoaPoint(fromAXPoint point: CGPoint, primaryHeight: CGFloat? = nil) -> NSPoint {
        let h = primaryHeight ?? primaryScreenHeight
        return NSPoint(x: point.x, y: h - point.y)
    }

    /// Computes the Tab Bar's Cocoa `NSRect` positioned flush at the top of the wrapped container frame.
    public static func tabBarCocoaFrame(
        windowAnchorAX: CGPoint,
        activeWindowWidth: CGFloat?,
        isEmpty: Bool,
        primaryHeight: CGFloat? = nil
    ) -> NSRect {
        if isEmpty {
            let size = emptyCardSize
            let axRect = CGRect(
                x: windowAnchorAX.x - containerBezel,
                y: windowAnchorAX.y - tabBarHeight - tabBarGap,
                width: size.width,
                height: size.height
            )
            return cocoaRect(fromAXRect: axRect, primaryHeight: primaryHeight)
        }

        let width = max(minTabBarWidth, activeWindowWidth ?? minTabBarWidth) + containerBezel * 2
        let axY = windowAnchorAX.y - tabBarHeight - tabBarGap
        let axRect = CGRect(x: windowAnchorAX.x - containerBezel, y: axY, width: width, height: tabBarHeight)
        return cocoaRect(fromAXRect: axRect, primaryHeight: primaryHeight)
    }

    /// Computes the full outer container Cocoa `NSRect` tightly wrapping the active (or backdrop) window.
    public static func containerCocoaFrame(
        windowAnchorAX: CGPoint,
        bodySize: CGSize,
        primaryHeight: CGFloat? = nil
    ) -> NSRect {
        let width = max(minTabBarWidth, bodySize.width) + containerBezel * 2
        let height = tabBarHeight + bodySize.height + containerBezel
        let axRect = CGRect(
            x: windowAnchorAX.x - containerBezel,
            y: windowAnchorAX.y - tabBarHeight,
            width: width,
            height: height
        )
        return cocoaRect(fromAXRect: axRect, primaryHeight: primaryHeight)
    }

    /// Given a Tab Bar (or empty drop card) Cocoa frame, computes the managed window's AX top-left anchor.
    public static func windowAnchorAX(fromTabBarCocoaFrame tabBarFrame: NSRect, primaryHeight: CGFloat? = nil) -> CGPoint {
        let barAX = axRect(fromCocoaRect: tabBarFrame, primaryHeight: primaryHeight)
        return CGPoint(x: barAX.origin.x + containerBezel, y: barAX.origin.y + tabBarHeight + tabBarGap)
    }

    /// Clamps a managed window anchor so the Tab Bar remains visible beneath the macOS menu bar on the target screen.
    public static func clampedWindowAnchorAX(_ anchor: CGPoint, windowWidth: CGFloat) -> CGPoint {
        let cocoaPt = cocoaPoint(fromAXPoint: anchor)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(cocoaPt) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return anchor }

        let visibleAX = axRect(fromCocoaRect: screen.visibleFrame)
        let minY = visibleAX.minY + tabBarHeight + tabBarGap
        let maxY = max(minY, visibleAX.maxY - 120)
        let minX = visibleAX.minX + containerBezel
        let maxX = max(minX, visibleAX.maxX - min(windowWidth, 240))

        return CGPoint(
            x: min(max(anchor.x, minX), maxX),
            y: min(max(anchor.y, minY), maxY)
        )
    }

    /// Computes a safe outer-screen corner position in AX coordinates to park an inactive window
    /// (leaving ~2px inside screen bounds, matching macOS clamping, without bleeding onto adjacent monitors).
    public static func cornerParkPointAX(
        forWindowSize windowSize: CGSize,
        nearAnchorAX anchor: CGPoint,
        screenFramesCocoa: [NSRect]? = nil,
        primaryHeight: CGFloat? = nil
    ) -> CGPoint {
        let frames = screenFramesCocoa ?? NSScreen.screens.map(\.frame)
        let h = primaryHeight ?? (frames.first?.height ?? primaryScreenHeight)
        guard !frames.isEmpty else {
            return CGPoint(x: 1400, y: 860)
        }

        let axFrames = frames.map { axRect(fromCocoaRect: $0, primaryHeight: h) }
        let targetScreenAX = axFrames.first(where: { $0.contains(anchor) }) ?? axFrames[0]

        // Prefer bottom-right of the current screen unless another monitor sits immediately to its right.
        let hasRightNeighbor = axFrames.contains { other in
            other != targetScreenAX &&
            abs(other.minX - targetScreenAX.maxX) < 30 &&
            other.maxY > targetScreenAX.minY &&
            other.minY < targetScreenAX.maxY
        }

        if !hasRightNeighbor {
            return CGPoint(
                x: targetScreenAX.maxX - 2,
                y: targetScreenAX.maxY - 2
            )
        }

        // Otherwise check bottom-left if no neighbor sits to its left.
        let hasLeftNeighbor = axFrames.contains { other in
            other != targetScreenAX &&
            abs(other.maxX - targetScreenAX.minX) < 30 &&
            other.maxY > targetScreenAX.minY &&
            other.minY < targetScreenAX.maxY
        }

        if !hasLeftNeighbor {
            return CGPoint(
                x: targetScreenAX.minX - windowSize.width + 2,
                y: targetScreenAX.maxY - 2
            )
        }

        // Fallback to the global bottom-right-most screen edge.
        let rightmost = axFrames.max(by: { $0.maxX < $1.maxX }) ?? targetScreenAX
        return CGPoint(
            x: rightmost.maxX - 2,
            y: rightmost.maxY - 2
        )
    }
}
