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
    func testSeveralPicturesPasteOneAfterAnother() {
        XCTAssertFalse(QSPastePolicy.pastesImagesOneByOne([]))
        XCTAssertFalse(QSPastePolicy.pastesImagesOneByOne([true]))
        XCTAssertTrue(QSPastePolicy.pastesImagesOneByOne([true, true]))
        XCTAssertTrue(QSPastePolicy.pastesImagesOneByOne([true, true, true]))
        XCTAssertFalse(QSPastePolicy.pastesImagesOneByOne([true, false]))
        XCTAssertFalse(QSPastePolicy.pastesImagesOneByOne([false, false]))
    }
    func testTargetExitOrFocusChangePreventsPaste() {
        XCTAssertFalse(QSPastePolicy.maySend(trusted: true, target: nil, frontmost: 8, own: 9))
        XCTAssertFalse(QSPastePolicy.maySend(trusted: true, target: 8, frontmost: 7, own: 9))
        XCTAssertFalse(QSPastePolicy.maySend(trusted: true, target: 9, frontmost: 9, own: 9))
        XCTAssertTrue(QSPastePolicy.maySend(trusted: true, target: 8, frontmost: 8, own: 9))
    }
    func testDismissDoesNotDeleteHistory() throws { var p = QSPromptState(item: try QSClipboardItem(text: "a"), now: 0); p.dismissed = true; XCTAssertEqual(p.item.text, "a"); XCTAssertTrue(p.expired(now: 0)) }
    func testExcludedAppNotPersisted() { XCTAssertFalse(QSClipboardPolicy.accept(types: ["org.nspasteboard.ConcealedType"], before: 1, after: 1, own: nil)) }
    func testHotkeyCollisionReported() { XCTAssertEqual(QSHotkeyResult.describe(-9878), "Clipboard shortcut is already in use. Choose another shortcut in Preferences.") }
    func testShiftInvertsPlainTextSetting() {
        XCTAssertFalse(QSPastePolicy.stripsFormatting(alwaysPlain: false, shiftHeld: false))
        XCTAssertTrue(QSPastePolicy.stripsFormatting(alwaysPlain: false, shiftHeld: true))
        XCTAssertTrue(QSPastePolicy.stripsFormatting(alwaysPlain: true, shiftHeld: false))
        XCTAssertFalse(QSPastePolicy.stripsFormatting(alwaysPlain: true, shiftHeld: true))
    }
    func testStalePasteDoesNotSendAnotherKeystroke() {
        let active = UUID()
        XCTAssertFalse(QSPastePolicy.shouldSendKeystroke(token: UUID(), active: active, writtenChange: 4, currentChange: 4, trusted: true, target: 8, frontmost: 8, own: 9))
        XCTAssertFalse(QSPastePolicy.shouldSendKeystroke(token: active, active: active, writtenChange: 4, currentChange: 5, trusted: true, target: 8, frontmost: 8, own: 9))
        XCTAssertTrue(QSPastePolicy.shouldSendKeystroke(token: active, active: active, writtenChange: 4, currentChange: 4, trusted: true, target: 8, frontmost: 8, own: 9))
    }
    func testHiddenSelectionIsNotThePasteTarget() {
        let shown = UUID(), hidden = UUID(), other = UUID()
        XCTAssertEqual(QSPastePolicy.visibleIndex(selectedID: hidden, displayedIDs: [shown, other]), 0)
        XCTAssertEqual(QSPastePolicy.visibleIndex(selectedID: other, displayedIDs: [shown, other]), 1)
        XCTAssertNil(QSPastePolicy.visibleIndex(selectedID: shown, displayedIDs: []))
    }
    func testHistoryCommandClickTogglesWithoutDroppingTheAnchor() {
        let order = ["a", "b", "c"]
        var selection = QSHistoryMultiSelect.empty
        selection = QSHistoryMultiSelect.toggle(current: selection, idsInOrder: order, id: "b")
        selection = QSHistoryMultiSelect.toggle(current: selection, idsInOrder: order, id: "c")
        XCTAssertEqual(selection.ids, Set(["b", "c"]))
        selection = QSHistoryMultiSelect.toggle(current: selection, idsInOrder: order, id: "b")
        XCTAssertEqual(selection.ids, Set(["c"]))
        XCTAssertEqual(selection.anchorID, "b")
    }
    func testHistoryShiftClickSelectsTheInclusiveRange() {
        var selection = QSHistoryMultiSelect(ids: [], anchorID: "a", focusID: "a")
        selection = QSHistoryMultiSelect.replaceRange(current: selection, idsInOrder: ["a", "b", "c", "d"], id: "c")
        XCTAssertEqual(selection.ids, Set(["a", "b", "c"]))
        XCTAssertEqual(QSHistoryMultiSelect.copyIDs(selection, idsInOrder: ["a", "b", "c", "d"]), ["a", "b", "c"])
    }
    func testHistoryFilterDropsMissingCardsAndKeepsTheRest() {
        let selection = QSHistoryMultiSelect(ids: ["a", "gone"], anchorID: "gone", focusID: "a")
        let reconciled = QSHistoryMultiSelect.reconcile(current: selection, idsInOrder: ["b", "a"])
        XCTAssertEqual(reconciled.ids, Set(["a"]))
        XCTAssertEqual(reconciled.focusID, "a")
        XCTAssertEqual(reconciled.anchorID, "a")
        let opened = QSHistoryMultiSelect.reconcile(current: .empty, idsInOrder: ["b", "a"])
        XCTAssertEqual(QSHistoryMultiSelect.copyIDs(opened, idsInOrder: ["b", "a"]), ["b"])
    }
    func testDeselectingFocusedCardKeepsRemainingCardAsCopyTarget() {
        let order = ["a", "b"]
        var selection = QSHistoryMultiSelect(ids: ["a", "b"], anchorID: "b", focusID: "b")
        selection = QSHistoryMultiSelect.toggle(current: selection, idsInOrder: order, id: "b")
        XCTAssertEqual(QSHistoryMultiSelect.copyIDs(selection, idsInOrder: order), ["a"])
    }

    func testHistoryHoverLeavesAnExistingSelectionAlone() {
        XCTAssertTrue(QSHistoryMultiSelect.hoverMovesAnchor(selectedCount: 0))
        XCTAssertFalse(QSHistoryMultiSelect.hoverMovesAnchor(selectedCount: 1))
        XCTAssertFalse(QSHistoryMultiSelect.hoverMovesAnchor(selectedCount: 3))
        let selection = QSHistoryMultiSelect(ids: ["a", "c"], anchorID: "a", focusID: "c")
        XCTAssertEqual(QSHistoryMultiSelect.dragIDs(current: selection, idsInOrder: ["a", "b", "c"], clickedID: "c"), ["a", "c"])
        XCTAssertEqual(QSHistoryMultiSelect.dragIDs(current: selection, idsInOrder: ["a", "b", "c"], clickedID: "b"), ["b"])
    }
    func testPlainClickPullsAMultiSelectionAndLeavesASingleCardAlone() {
        let order = ["a", "b", "c", "d"]
        let group = QSHistoryMultiSelect(ids: ["a", "c"], anchorID: "a", focusID: "c")
        XCTAssertEqual(QSHistoryMultiSelect.pullIDs(current: group, idsInOrder: order, clickedID: "c"), ["a", "c"])
        XCTAssertEqual(QSHistoryMultiSelect.pullIDs(current: group, idsInOrder: order, clickedID: "a"), ["a", "c"])
        XCTAssertEqual(QSHistoryMultiSelect.pullIDs(current: group, idsInOrder: order, clickedID: "b"), ["b"])
        let one = QSHistoryMultiSelect(ids: ["b"], anchorID: "b", focusID: "b")
        XCTAssertEqual(QSHistoryMultiSelect.pullIDs(current: one, idsInOrder: order, clickedID: "b"), ["b"])
        XCTAssertEqual(QSHistoryMultiSelect.pullIDs(current: .empty, idsInOrder: order, clickedID: "d"), ["d"])
        XCTAssertEqual(QSHistoryMultiSelect.dragIDs(current: group, idsInOrder: order, clickedID: "a"), ["a", "c"])
        XCTAssertEqual(QSHistoryMultiSelect.dragIDs(current: group, idsInOrder: order, clickedID: "d"), ["d"])
    }
    func testScrollGroupPastesTogetherUnlessAManualSelectionWins() {
        let order = ["top", "mid", "bot", "other"]
        let groups = ["top": "scroll", "mid": "scroll", "bot": "scroll"]
        let alone = QSHistoryMultiSelect(ids: ["top"], anchorID: "top", focusID: "top")
        XCTAssertEqual(QSHistoryMultiSelect.plainPasteIDs(clickedID: "top", groupIDs: groups, idsInOrder: order, selection: alone), ["top", "mid", "bot"])
        XCTAssertEqual(QSHistoryMultiSelect.plainPasteIDs(clickedID: "mid", groupIDs: groups, idsInOrder: order, selection: .empty), ["top", "mid", "bot"])
        XCTAssertEqual(QSHistoryMultiSelect.plainPasteIDs(clickedID: "other", groupIDs: groups, idsInOrder: order, selection: .empty), ["other"])
        let manual = QSHistoryMultiSelect(ids: ["top", "other"], anchorID: "top", focusID: "other")
        XCTAssertEqual(QSHistoryMultiSelect.plainPasteIDs(clickedID: "top", groupIDs: groups, idsInOrder: order, selection: manual), ["top", "other"])
        XCTAssertEqual(QSHistoryMultiSelect.plainPasteIDs(clickedID: "bot", groupIDs: groups, idsInOrder: ["top", "bot"], selection: .empty), ["top", "bot"])
        XCTAssertEqual(QSHistoryMultiSelect.plainPasteIDs(clickedID: "top", groupIDs: groups, idsInOrder: ["top", "other"], selection: .empty), ["top"])
    }
    func testHistoryArrowCollapsesAndShiftArrowExtends() {
        let order = ["a", "b", "c"]
        let start = QSHistoryMultiSelect(ids: ["a", "c"], anchorID: "a", focusID: "a")
        let collapsed = QSHistoryMultiSelect.step(current: start, idsInOrder: order, delta: 1, extend: false)
        XCTAssertEqual(collapsed.ids, Set(["b"]))
        let extended = QSHistoryMultiSelect.step(current: QSHistoryMultiSelect(ids: ["a"], anchorID: "a", focusID: "a"), idsInOrder: order, delta: 2, extend: true)
        XCTAssertEqual(extended.ids, Set(["a", "b", "c"]))
        let added = QSHistoryMultiSelect.addRange(current: QSHistoryMultiSelect(ids: ["d"], anchorID: "a", focusID: "a"), idsInOrder: ["a", "b", "c", "d"], id: "b")
        XCTAssertEqual(added.ids, Set(["a", "b", "d"]))
    }
}
