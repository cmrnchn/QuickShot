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
    static func maySend(trusted: Bool, target: Int32?, frontmost: Int32?, own: Int32) -> Bool { trusted && target != nil && target == frontmost && target != own }
}
nonisolated enum QSHotkeyResult {
    static func describe(_ status: Int32) -> String { status == 0 ? "" : "Clipboard shortcut is already in use. Choose another shortcut in Preferences." }
}
