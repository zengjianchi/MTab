import XCTest
@testable import MTabCore

@MainActor
final class TabGroupLogicTests: XCTestCase {
    private func makeDummyTab(wid: CGWindowID, title: String, size: CGSize = CGSize(width: 800, height: 600)) -> TabItem {
        TabItem(
            cgWindowID: wid,
            pid: 1000 + Int32(wid),
            appName: title,
            title: title,
            size: size
        )
    }

    func testControlTabCyclingWrapsForwardAndBackward() {
        let group = TabGroup(name: "Test")
        let t1 = makeDummyTab(wid: 1, title: "梦幻西游-1")
        let t2 = makeDummyTab(wid: 2, title: "梦幻西游-2")
        let t3 = makeDummyTab(wid: 3, title: "梦幻西游-3")

        group.addTab(t1)
        group.addTab(t2, activate: false)
        group.addTab(t3, activate: false)

        XCTAssertEqual(group.activeTab?.cgWindowID, 1)

        XCTAssertEqual(group.selectNextTab()?.cgWindowID, 2)
        XCTAssertEqual(group.selectNextTab()?.cgWindowID, 3)
        XCTAssertEqual(group.selectNextTab()?.cgWindowID, 1)

        XCTAssertEqual(group.selectPreviousTab()?.cgWindowID, 3)
        XCTAssertEqual(group.selectPreviousTab()?.cgWindowID, 2)
        XCTAssertEqual(group.selectPreviousTab()?.cgWindowID, 1)
    }

    func testDeduplicateSameCGWindowID() {
        let group = TabGroup(name: "Apps")
        let t1 = makeDummyTab(wid: 42, title: "WeChat")
        let dup = makeDummyTab(wid: 42, title: "WeChat")

        XCTAssertTrue(group.addTab(t1))
        XCTAssertFalse(group.addTab(dup))
        XCTAssertEqual(group.tabs.count, 1)
    }

    func testRemoveActiveTabSelectsNeighbor() {
        let group = TabGroup(name: "Apps")
        let t1 = makeDummyTab(wid: 10, title: "WeChat")
        let t2 = makeDummyTab(wid: 11, title: "QQ")
        let t3 = makeDummyTab(wid: 12, title: "DingTalk")

        group.addTab(t1)
        group.addTab(t2)
        group.addTab(t3, activate: false)

        XCTAssertEqual(group.activeTab?.cgWindowID, 11)
        _ = group.removeTab(cgWindowID: 11)
        XCTAssertEqual(group.activeTab?.cgWindowID, 12)
        _ = group.removeTab(cgWindowID: 12)
        XCTAssertEqual(group.activeTab?.cgWindowID, 10)
        _ = group.removeTab(cgWindowID: 10)
        XCTAssertNil(group.activeTab)
    }

    func testMaxTabSizeTracksLargestDimensionsAcrossMixedApps() {
        let group = TabGroup(name: "Mixed")
        group.addTab(makeDummyTab(wid: 1, title: "梦幻西游", size: CGSize(width: 1024, height: 768)))
        group.addTab(makeDummyTab(wid: 2, title: "微信", size: CGSize(width: 1150, height: 720)))
        group.addTab(makeDummyTab(wid: 3, title: "钉钉", size: CGSize(width: 980, height: 840)))

        let maxSize = group.maxTabSize
        XCTAssertEqual(maxSize.width, 1150, accuracy: 0.001)
        XCTAssertEqual(maxSize.height, 840, accuracy: 0.001)
    }

    func testSelectTabByIndex() {
        let group = TabGroup(name: "Indexed")
        group.addTab(makeDummyTab(wid: 1, title: "A"))
        group.addTab(makeDummyTab(wid: 2, title: "B"), activate: false)
        group.addTab(makeDummyTab(wid: 3, title: "C"), activate: false)

        XCTAssertEqual(group.selectTab(at: 2)?.cgWindowID, 3)
        XCTAssertEqual(group.activeTab?.cgWindowID, 3)
        XCTAssertNil(group.selectTab(at: 5))
        XCTAssertEqual(group.activeTab?.cgWindowID, 3)
    }
}
