import Foundation
import XCTest
final class QuickShotCaptureBridgeTests: XCTestCase {
    func testCopyMatchesExactCommittedCapture() {
        let bridge = QSCaptureLink(id: "capture-a", hash: "pixels-a", committed: true)
        XCTAssertEqual(bridge.editableID(for: "pixels-a"), "capture-a"); XCTAssertNil(bridge.editableID(for: "pixels-b"))
    }
    func testFailedCaptureSaveHasNoHistoryLink() { XCTAssertNil(QSCaptureLink(id: "capture", hash: "a", committed: false).editableID(for: "a")) }
    func testMissingEditableSidecarUsesFlattenedImage() { XCTAssertFalse(QSCaptureLink.canRestoreEditable(sidecarsValid: false, matchingRevision: true)); XCTAssertFalse(QSCaptureLink.canRestoreEditable(sidecarsValid: true, matchingRevision: false)) }
    func testRevisionChangedDuringHashReadCannotRestoreEditable() {
        XCTAssertFalse(QSCaptureLink.sameRevision(verified: "A", current: "B"))
        XCTAssertFalse(QSCaptureLink.sameRevision(verified: "A", current: nil))
        XCTAssertTrue(QSCaptureLink.sameRevision(verified: "A", current: "A"))
    }
}
