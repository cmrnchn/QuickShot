import Cocoa

@MainActor
enum QSScreenshotWorkspaceHost {
    static func wrap(_ editor: NSView, window: NSWindow) -> NSView {
        // Clipboard history is summoned separately with ⌘⇧V. An editor must
        // devote its viewport to the capture instead of a second persistent shelf.
        QSTheme.applyWindow(window)
        window.minSize.height = max(540, window.minSize.height)
        return editor
    }
}
