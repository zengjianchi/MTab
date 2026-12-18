import XCTest
@testable import MTabCore

final class ScreenGeometryTests: XCTestCase {
    func testAXToCocoaRectRoundTrip() {
        let primaryHeight: CGFloat = 1080
        let axRect = CGRect(x: 150, y: 200, width: 800, height: 600)
        let cocoaRect = ScreenGeometry.cocoaRect(fromAXRect: axRect, primaryHeight: primaryHeight)

        XCTAssertEqual(cocoaRect.origin.x, 150, accuracy: 0.001)
        XCTAssertEqual(cocoaRect.origin.y, 280, accuracy: 0.001)
        XCTAssertEqual(cocoaRect.width, 800, accuracy: 0.001)
        XCTAssertEqual(cocoaRect.height, 600, accuracy: 0.001)

        let roundTripped = ScreenGeometry.axRect(fromCocoaRect: cocoaRect, primaryHeight: primaryHeight)
        XCTAssertEqual(roundTripped.origin.x, axRect.origin.x, accuracy: 0.001)
        XCTAssertEqual(roundTripped.origin.y, axRect.origin.y, accuracy: 0.001)
        XCTAssertEqual(roundTripped.width, axRect.width, accuracy: 0.001)
        XCTAssertEqual(roundTripped.height, axRect.height, accuracy: 0.001)
    }

    func testTabBarFrameAlignsDirectlyAboveWindowAnchor() {
        let primaryHeight: CGFloat = 1000
        let anchor = CGPoint(x: 300, y: 200)
        let tabBarCocoa = ScreenGeometry.tabBarCocoaFrame(
            windowAnchorAX: anchor,
            activeWindowWidth: 1024,
            isEmpty: false,
            primaryHeight: primaryHeight
        )
        let derivedAnchor = ScreenGeometry.windowAnchorAX(
            fromTabBarCocoaFrame: tabBarCocoa,
            primaryHeight: primaryHeight
        )

        XCTAssertEqual(tabBarCocoa.width, 1024 + ScreenGeometry.containerBezel * 2, accuracy: 0.001)
        XCTAssertEqual(tabBarCocoa.height, ScreenGeometry.tabBarHeight, accuracy: 0.001)
        XCTAssertEqual(derivedAnchor.x, anchor.x, accuracy: 0.001)
        XCTAssertEqual(derivedAnchor.y, anchor.y, accuracy: 0.001)
    }

    func testTabBarRespectsMinimumWidthForNarrowWindows() {
        let tabBarCocoa = ScreenGeometry.tabBarCocoaFrame(
            windowAnchorAX: CGPoint(x: 100, y: 200),
            activeWindowWidth: 180,
            isEmpty: false,
            primaryHeight: 900
        )
        XCTAssertEqual(tabBarCocoa.width, ScreenGeometry.minTabBarWidth + ScreenGeometry.containerBezel * 2, accuracy: 0.001)
    }

    func testContainerWrapsTightlyAroundActiveWindow() {
        let primaryHeight: CGFloat = 1000
        let anchor = CGPoint(x: 200, y: 150)
        let bodySize = CGSize(width: 800, height: 600)
        let containerCocoa = ScreenGeometry.containerCocoaFrame(
            windowAnchorAX: anchor,
            bodySize: bodySize,
            primaryHeight: primaryHeight
        )
        let containerAX = ScreenGeometry.axRect(fromCocoaRect: containerCocoa, primaryHeight: primaryHeight)

        XCTAssertEqual(containerAX.origin.x, anchor.x - ScreenGeometry.containerBezel, accuracy: 0.001)
        XCTAssertEqual(containerAX.origin.y, anchor.y - ScreenGeometry.tabBarHeight, accuracy: 0.001)
        XCTAssertEqual(containerAX.width, bodySize.width + ScreenGeometry.containerBezel * 2, accuracy: 0.001)
        XCTAssertEqual(containerAX.height, ScreenGeometry.tabBarHeight + bodySize.height + ScreenGeometry.containerBezel, accuracy: 0.001)
    }

    func testEmptyCardAnchorRoundTripDoesNotJumpDownward() {
        let primaryHeight: CGFloat = 1000
        let anchor = CGPoint(x: 240, y: 180)
        let emptyFrame = ScreenGeometry.tabBarCocoaFrame(
            windowAnchorAX: anchor,
            activeWindowWidth: nil,
            isEmpty: true,
            primaryHeight: primaryHeight
        )
        let derivedAnchor = ScreenGeometry.windowAnchorAX(
            fromTabBarCocoaFrame: emptyFrame,
            primaryHeight: primaryHeight
        )

        XCTAssertEqual(derivedAnchor.x, anchor.x, accuracy: 0.001)
        XCTAssertEqual(derivedAnchor.y, anchor.y, accuracy: 0.001)
    }

    func testCornerParkPointSingleScreenUsesBottomRight() {
        let screen = NSRect(x: 0, y: 0, width: 1920, height: 1080)
        let park = ScreenGeometry.cornerParkPointAX(
            forWindowSize: CGSize(width: 800, height: 600),
            nearAnchorAX: CGPoint(x: 300, y: 200),
            screenFramesCocoa: [screen],
            primaryHeight: 1080
        )
        XCTAssertEqual(park.x, 1918, accuracy: 0.001)
        XCTAssertEqual(park.y, 1078, accuracy: 0.001)
    }

    func testCornerParkPointAvoidsBleedingIntoRightMonitor() {
        let leftScreen = NSRect(x: 0, y: 0, width: 1920, height: 1080)
        let rightScreen = NSRect(x: 1920, y: 0, width: 1920, height: 1080)
        let park = ScreenGeometry.cornerParkPointAX(
            forWindowSize: CGSize(width: 800, height: 600),
            nearAnchorAX: CGPoint(x: 400, y: 200),
            screenFramesCocoa: [leftScreen, rightScreen],
            primaryHeight: 1080
        )
        XCTAssertEqual(park.x, -798, accuracy: 0.001)
        XCTAssertEqual(park.y, 1078, accuracy: 0.001)
    }
}
