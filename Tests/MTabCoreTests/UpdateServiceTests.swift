import Foundation
import XCTest
@testable import MTabCore

final class UpdateServiceTests: XCTestCase {
    func testVersionComparisonHandlesLeadingVAndMultiDigitComponents() {
        XCTAssertTrue(UpdateService.isVersion("v1.0.1", newerThan: "1.0.0"))
        XCTAssertTrue(UpdateService.isVersion("v1.10.0", newerThan: "v1.2.0"))
        XCTAssertTrue(UpdateService.isVersion("2.0", newerThan: "1.9.9"))

        XCTAssertFalse(UpdateService.isVersion("v1.0.0", newerThan: "1.0.0"))
        XCTAssertFalse(UpdateService.isVersion("1.0.0", newerThan: "v1.0.0"))
        XCTAssertFalse(UpdateService.isVersion("v0.9.9", newerThan: "1.0.0"))
    }

    func testReleaseInfoPrefersZipForAutoInstallAndDmgForBrowserDownload() {
        let dto = GitHubReleaseDTO(
            tagName: "v1.0.1",
            htmlURL: "https://github.com/zengjianchi/MTab/releases/tag/v1.0.1",
            body: "Bug fixes",
            assets: [
                .init(name: "MTab-1.0.1-macOS.dmg", browserDownloadURL: "https://example.com/MTab-1.0.1-macOS.dmg"),
                .init(name: "MTab-1.0.1-macOS.zip", browserDownloadURL: "https://example.com/MTab-1.0.1-macOS.zip")
            ]
        )

        let info = UpdateService.releaseInfo(from: dto)
        XCTAssertEqual(info.version, "1.0.1")
        XCTAssertEqual(info.downloadURL?.absoluteString, "https://example.com/MTab-1.0.1-macOS.dmg")
        XCTAssertEqual(info.autoInstallURL?.absoluteString, "https://example.com/MTab-1.0.1-macOS.zip")
    }

    func testTargetInstallURLUsesBundleWhenAppAndFallsBackToApplications() {
        let appBundle = URL(fileURLWithPath: "/Users/test/Applications/MTab.app")
        XCTAssertEqual(UpdateService.targetInstallURL(bundleURL: appBundle), appBundle)

        let devBinary = URL(fileURLWithPath: "/Users/test/code/MTab/.build/debug")
        XCTAssertEqual(UpdateService.targetInstallURL(bundleURL: devBinary).path, "/Applications/MTab.app")
    }

    func testPrepareAppBundleExtractsAndValidatesZipArchive() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("UpdateServiceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let sourceApp = tempRoot.appendingPathComponent("source/MTab.app", isDirectory: true)
        let contentsDir = sourceApp.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contentsDir, withIntermediateDirectories: true)
        let plist: NSDictionary = ["CFBundleIdentifier": UpdateService.expectedBundleIdentifier]
        XCTAssertTrue(plist.write(to: contentsDir.appendingPathComponent("Info.plist"), atomically: true))

        let zipURL = tempRoot.appendingPathComponent("MTab-1.0.1-macOS.zip")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", sourceApp.path, zipURL.path]
        try ditto.run()
        ditto.waitUntilExit()
        XCTAssertEqual(ditto.terminationStatus, 0)

        let stagingDir = tempRoot.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let prepared = try await UpdateService.prepareAppBundle(fromArchive: zipURL, stagingDir: stagingDir)
        XCTAssertEqual(prepared.lastPathComponent, "MTab.app")
        XCTAssertTrue(FileManager.default.fileExists(atPath: prepared.appendingPathComponent("Contents/Info.plist").path))
    }
}
