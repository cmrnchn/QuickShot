import Foundation

nonisolated struct QSPromptState {
    let item: QSClipboardItem
    private var deadline: TimeInterval
    private var remaining: TimeInterval = 5
    private var hovering = false
    var dismissed = false
    init(item: QSClipboardItem, now: TimeInterval) { self.item = item; deadline = now + 5 }
    mutating func setHovering(_ value: Bool, now: TimeInterval) {
        guard hovering != value else { return }
        if value { remaining = max(0, deadline - now) } else { deadline = now + remaining }
        hovering = value
    }
    func expired(now: TimeInterval) -> Bool { dismissed || (!hovering && now >= deadline) }
}
nonisolated enum QSPastePolicy {
    /// Shelf setting. Shift inverts it: off means Shift strips formatting, on means Shift keeps it.
    static let alwaysPlainDefaultsKey = "qsAlwaysPastePlainText"

    static func maySend(trusted: Bool, target: Int32?, frontmost: Int32?, own: Int32) -> Bool { trusted && target != nil && target == frontmost && target != own }

    /// Several pictures are pasted one after another. One clipboard write only delivers the first picture in most apps.
    static func pastesImagesOneByOne(_ kindsAreImages: [Bool]) -> Bool { kindsAreImages.count > 1 && kindsAreImages.allSatisfy { $0 } }

    static func stripsFormatting(alwaysPlain: Bool, shiftHeld: Bool) -> Bool { alwaysPlain != shiftHeld }

    static func stillOwnsClipboard(written: Int, current: Int) -> Bool { written == current }

    /// A scheduled Cmd-V runs only for the latest paste, and only while that write is still on the pasteboard.
    static func shouldSendKeystroke(token: UUID, active: UUID, writtenChange: Int, currentChange: Int, trusted: Bool, target: Int32?, frontmost: Int32?, own: Int32) -> Bool {
        token == active && stillOwnsClipboard(written: writtenChange, current: currentChange) && maySend(trusted: trusted, target: target, frontmost: frontmost, own: own)
    }

    /// The card the shelf is showing. A selection hidden by search or a filter is not the paste target.
    static func visibleIndex(selectedID: UUID?, displayedIDs: [UUID]) -> Int? {
        if let selectedID, let index = displayedIDs.firstIndex(of: selectedID) { return index }
        return displayedIDs.isEmpty ? nil : 0
    }
}

/// Screenshot-history selection. Plain click stays outside this type and copies one capture.
/// Membership is entry ids so a filter refresh can drop cards that are no longer visible.
nonisolated struct QSHistoryMultiSelect: Equatable {
    var ids: Set<String>
    var anchorID: String?
    var focusID: String?

    static let empty = QSHistoryMultiSelect(ids: [], anchorID: nil, focusID: nil)

    /// Hover follows the pointer only before a selection exists, so a later Cmd- or Shift-click keeps its anchor.
    static func hoverMovesAnchor(selectedCount: Int) -> Bool { selectedCount == 0 }

    static func toggle(current: QSHistoryMultiSelect, idsInOrder: [String], id: String) -> QSHistoryMultiSelect {
        guard idsInOrder.contains(id) else { return current }
        var ids = current.ids
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        return QSHistoryMultiSelect(ids: ids, anchorID: id, focusID: id)
    }

    static func replaceRange(current: QSHistoryMultiSelect, idsInOrder: [String], id: String) -> QSHistoryMultiSelect {
        let anchor = current.anchorID ?? current.focusID ?? id
        return range(idsInOrder: idsInOrder, anchorID: anchor, focusID: id, base: [])
    }

    static func addRange(current: QSHistoryMultiSelect, idsInOrder: [String], id: String) -> QSHistoryMultiSelect {
        let anchor = current.anchorID ?? current.focusID ?? id
        return range(idsInOrder: idsInOrder, anchorID: anchor, focusID: id, base: current.ids)
    }

    static func step(current: QSHistoryMultiSelect, idsInOrder: [String], delta: Int, extend: Bool) -> QSHistoryMultiSelect {
        guard !idsInOrder.isEmpty else { return .empty }
        let start: Int
        if let focus = current.focusID, let index = idsInOrder.firstIndex(of: focus) {
            start = index
        } else {
            start = delta > 0 ? -1 : idsInOrder.count
        }
        let next = min(max(0, start + delta), idsInOrder.count - 1)
        let id = idsInOrder[next]
        if extend {
            let anchor = current.anchorID.flatMap { idsInOrder.contains($0) ? $0 : nil } ?? current.focusID.flatMap { idsInOrder.contains($0) ? $0 : nil } ?? id
            return range(idsInOrder: idsInOrder, anchorID: anchor, focusID: id, base: [])
        }
        return QSHistoryMultiSelect(ids: [id], anchorID: id, focusID: id)
    }

    static func reconcile(current: QSHistoryMultiSelect, idsInOrder: [String]) -> QSHistoryMultiSelect {
        guard let first = idsInOrder.first else { return .empty }
        let kept = current.ids.intersection(Set(idsInOrder))
        let focus = current.focusID.flatMap { idsInOrder.contains($0) ? $0 : nil } ?? first
        let anchor = current.anchorID.flatMap { idsInOrder.contains($0) ? $0 : nil } ?? focus
        return QSHistoryMultiSelect(ids: kept, anchorID: anchor, focusID: focus)
    }

    static func focusIndex(_ selection: QSHistoryMultiSelect, idsInOrder: [String]) -> Int {
        guard let focus = selection.focusID, let index = idsInOrder.firstIndex(of: focus) else { return idsInOrder.isEmpty ? -1 : 0 }
        return index
    }

    /// Explicit selections take precedence over keyboard focus.
    static func copyIDs(_ selection: QSHistoryMultiSelect, idsInOrder: [String]) -> [String] {
        let ordered = idsInOrder.filter { selection.ids.contains($0) }
        if !ordered.isEmpty { return ordered }
        if let focus = selection.focusID, idsInOrder.contains(focus) { return [focus] }
        return ordered
    }

    /// A plain click on a card inside a multi-selection pulls the whole selection. Any other card pulls just that card.
    static func pullIDs(current: QSHistoryMultiSelect, idsInOrder: [String], clickedID: String) -> [String] {
        let group = copyIDs(current, idsInOrder: idsInOrder)
        if group.count > 1, group.contains(clickedID) { return group }
        return [clickedID]
    }

    /// Scroll snaps that share a group paste together, in shelf order. A manual selection of two or more still wins.
    static func plainPasteIDs(clickedID: String, groupIDs: [String: String], idsInOrder: [String], selection: QSHistoryMultiSelect) -> [String] {
        let manual = pullIDs(current: selection, idsInOrder: idsInOrder, clickedID: clickedID)
        if manual.count > 1 { return manual }
        guard let group = groupIDs[clickedID] else { return [clickedID] }
        let members = idsInOrder.filter { groupIDs[$0] == group }
        return members.count > 1 ? members : [clickedID]
    }

    /// Dragging a card that belongs to a multi-selection drags the whole selection, in shelf order.
    static func dragIDs(current: QSHistoryMultiSelect, idsInOrder: [String], clickedID: String) -> [String] {
        let ordered = idsInOrder.filter { current.ids.contains($0) }
        if ordered.count > 1, ordered.contains(clickedID) { return ordered }
        return [clickedID]
    }

    private static func range(idsInOrder: [String], anchorID: String, focusID: String, base: Set<String>) -> QSHistoryMultiSelect {
        guard let start = idsInOrder.firstIndex(of: anchorID), let end = idsInOrder.firstIndex(of: focusID) else {
            return QSHistoryMultiSelect(ids: base.union([focusID]), anchorID: anchorID, focusID: focusID)
        }
        let slice = Set(idsInOrder[min(start, end)...max(start, end)])
        return QSHistoryMultiSelect(ids: base.union(slice), anchorID: anchorID, focusID: focusID)
    }
}
nonisolated enum QSHotkeyResult {
    static func describe(_ status: Int32) -> String { status == 0 ? "" : "Clipboard shortcut is already in use. Choose another shortcut in Preferences." }
}
