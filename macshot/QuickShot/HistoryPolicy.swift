import Cocoa

nonisolated enum QSHistoryLayout {
    static func frame(in visible: NSRect) -> NSRect {
        NSRect(x: visible.minX, y: visible.minY, width: visible.width, height: min(visible.height, max(400, min(480, visible.height * 0.46))))
    }
}
