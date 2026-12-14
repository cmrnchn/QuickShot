import Cocoa

@MainActor
enum QSScreenshotWorkspaceHost {
    static func wrap(_ editor: NSView, window: NSWindow) -> NSView {
        // History opens on its own. An editor keeps the viewport for the capture.
        QSTheme.applyWindow(window)
        window.minSize.height = max(540, window.minSize.height)
        return editor
    }
}
