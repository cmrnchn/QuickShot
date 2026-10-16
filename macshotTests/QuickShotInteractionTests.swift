import Cocoa
import XCTest

final class QuickShotInteractionTests: XCTestCase {
    func testPromptKeepsOriginalItemAfterNewCopy() throws {
        let a = try QSClipboardItem(text: "a"), b = try QSClipboardItem(text: "b")
        let prompt = QSPromptState(item: a, now: 0)
        XCTAssertNotEqual(prompt.item.id, b.id); XCTAssertEqual(prompt.item.text, "a")
    }
    func testPromptPausesDismissalDuringInteraction() throws {
        var p = QSPromptState(item: try QSClipboardItem(text: "a"), now: 0)
        p.setHovering(true, now: 2); XCTAssertFalse(p.expired(now: 99))
        p.setHovering(false, now: 99); XCTAssertFalse(p.expired(now: 101)); XCTAssertTrue(p.expired(now: 103))
    }
    func testPasteDeniedCopiesWithoutKeystrokes() { XCTAssertFalse(QSPastePolicy.maySend(trusted: false, target: 8, frontmost: 8, own: 9)) }
    func testTargetExitOrFocusChangePreventsPaste() {
        XCTAssertFalse(QSPastePolicy.maySend(trusted: true, target: nil, frontmost: 8, own: 9))
        XCTAssertFalse(QSPastePolicy.maySend(trusted: true, target: 8, frontmost: 7, own: 9))
        XCTAssertFalse(QSPastePolicy.maySend(trusted: true, target: 9, frontmost: 9, own: 9))
        XCTAssertTrue(QSPastePolicy.maySend(trusted: true, target: 8, frontmost: 8, own: 9))
    }
    func testDismissDoesNotDeleteHistory() throws { var p = QSPromptState(item: try QSClipboardItem(text: "a"), now: 0); p.dismissed = true; XCTAssertEqual(p.item.text, "a"); XCTAssertTrue(p.expired(now: 0)) }
    func testExcludedAppNotPersisted() { XCTAssertFalse(QSClipboardPolicy.accept(types: ["org.nspasteboard.ConcealedType"], before: 1, after: 1, own: nil)) }
    func testHotkeyCollisionReported() { XCTAssertEqual(QSHotkeyResult.describe(-9878), "Clipboard shortcut is already in use. Choose another shortcut in Preferences.") }
}
