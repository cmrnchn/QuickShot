import Cocoa
import XCTest

/// Features macshot 4.4 has that QuickShot used to compile out.
final class QuickShotMacshotParityTests: XCTestCase {

    private static let repoRoot: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    func testScreenCapturePrewarmWaitsForPermission() {
        XCTAssertFalse(ScreenCaptureManager.shouldPrewarm(hasScreenCaptureAccess: false))
        XCTAssertTrue(ScreenCaptureManager.shouldPrewarm(hasScreenCaptureAccess: true))
        // Returns immediately when this process has no Screen Recording grant,
        // and only enumerates displays when the grant is already in place.
        ScreenCaptureManager.prewarm()
    }

    func testQuickShotDeclaresTheSameVideoDocumentsAsMacshot() throws {
        let quickShot = try contentTypes(in: "Configuration/QuickShot-Info.plist")
        let macshot = try contentTypes(in: "macshot/Info.plist")
        for type in ["public.mpeg-4", "com.apple.quicktime-movie", "com.apple.m4v-video"] {
            XCTAssertTrue(quickShot.contains(type), type)
            XCTAssertTrue(macshot.contains(type), type)
        }
    }

    func testQuickShotRefusesTheMacshotUpdateFeed() throws {
        XCTAssertNil(UpdateFeedPolicy.dedicatedFeed(urlString: UpdateFeedPolicy.upstreamMacshotFeed))
        XCTAssertNil(UpdateFeedPolicy.dedicatedFeed(urlString: "https://github.com/sw33tLie/macshot/raw/main/appcast.xml"))
        XCTAssertNil(UpdateFeedPolicy.dedicatedFeed(urlString: "not a url"))
        XCTAssertNil(UpdateFeedPolicy.dedicatedFeed(urlString: "http://github.com/CMRNCHN/QuickShot/releases/latest/download/appcast.xml"))

        let releases = try XCTUnwrap(UpdateFeedPolicy.dedicatedFeed(urlString: UpdateFeedPolicy.quickShotFeed))
        XCTAssertTrue(UpdateFeedPolicy.isQuickShotReleasesFeed(releases))
        XCTAssertEqual(releases.absoluteString, "https://github.com/CMRNCHN/QuickShot/releases/latest/download/appcast.xml")
        XCTAssertFalse(UpdateFeedPolicy.isQuickShotReleasesFeed(try XCTUnwrap(URL(string: "https://github.com/sw33tLie/macshot/releases/latest/download/appcast.xml"))))
        XCTAssertNil(UpdateFeedPolicy.dedicatedFeed(from: [:]))

        let dedicated = try XCTUnwrap(UpdateFeedPolicy.dedicatedFeed(
            urlString: "https://updates.example.com/quickshot/appcast.xml"))
        XCTAssertEqual(dedicated.host, "updates.example.com")

        let plist = try propertyList("Configuration/QuickShot-Info.plist")
        let feed = try XCTUnwrap(UpdateFeedPolicy.dedicatedFeed(from: plist))
        XCTAssertEqual(feed.absoluteString, UpdateFeedPolicy.quickShotFeed)
        XCTAssertEqual(plist["SUEnableAutomaticChecks"] as? Bool, true)
        XCTAssertEqual(plist["SUPublicEDKey"] as? String, "pESof+HfAgtucP8IAglzk4oLlBFyPfTQWSZc4VYuXnY=")
        XCTAssertNotEqual(plist["SUPublicEDKey"] as? String, "+5RTT9lGyoeOYAYuNfCdPhxugmruYvRDyFXgk6VPY1c=")
    }

    func testWebcamSnapDefaultsOnAndCanBeTurnedOff() {
        withDefaults([WebcamPlacement.snapKey: nil]) {
            XCTAssertTrue(WebcamPlacement.snapsToCorners)
        }
        withDefaults([WebcamPlacement.snapKey: false]) {
            XCTAssertFalse(WebcamPlacement.snapsToCorners)
        }
        let bounds = NSRect(x: 0, y: 0, width: 800, height: 600)
        let corner = WebcamPlacement.cornerFrame(.topLeft, size: 120, in: bounds)
        let nearby = corner.offsetBy(dx: 10, dy: -8)
        XCTAssertEqual(WebcamPlacement.snapCorner(for: nearby, in: bounds), .topLeft)
        let middle = NSRect(x: 300, y: 240, width: 120, height: 120)
        XCTAssertNil(WebcamPlacement.snapCorner(for: middle, in: bounds))
    }

    private func propertyList(_ relativePath: String) throws -> [String: Any] {
        let url = Self.repoRoot.appendingPathComponent(relativePath)
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try XCTUnwrap(plist as? [String: Any])
    }

    private func contentTypes(in relativePath: String) throws -> Set<String> {
        let plist = try propertyList(relativePath)
        let documents = try XCTUnwrap(plist["CFBundleDocumentTypes"] as? [[String: Any]])
        return Set(documents.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] })
    }
}
