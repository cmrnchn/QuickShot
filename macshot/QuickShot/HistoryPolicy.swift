import Cocoa

nonisolated enum QSHistoryLayout {
    static func frame(in visible: NSRect) -> NSRect {
        let width = min(1000, max(0, visible.width - 32))
        let height = min(244, max(0, visible.height - 32))
        return NSRect(x: visible.midX - width / 2, y: visible.minY + 16, width: width, height: height)
    }
}
