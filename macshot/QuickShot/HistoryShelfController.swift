import Cocoa

@MainActor
final class QSHistoryShelfController: NSWindowController, NSWindowDelegate {
    init(coordinator: QSCoordinator) {
        let frame = QSHistoryLayout.frame(in: NSScreen.preferredVisibleFrame)
        let window = QSHistoryPanel(contentRect: frame, styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        window.title = "QuickShot · Clipboard History"; window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false; window.level = .floating
        window.minSize = NSSize(width: min(800, frame.width), height: 400)
        super.init(window: window); window.delegate = self
        let root = QSBackgroundView(frame: NSRect(origin: .zero, size: frame.size))
        let shelf = QSClipboardShelfView(coordinator: coordinator, expanded: true)
        let privacy = QSUI.label("On-device OCR · Local history · No uploads   |   Select a card, then Open editor only when you need it", size: 12)
        let body = QSUI.stack([shelf, QSUI.wrapped(privacy, inset: 8)], spacing: 0)
        shelf.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        QSUI.pin(body, to: root); window.contentView = root
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func present() {
        window?.setFrame(QSHistoryLayout.frame(in: NSScreen.preferredVisibleFrame), display: true)
        showWindow(nil); window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func windowWillClose(_ notification: Notification) { (NSApp.delegate as? AppDelegate)?.returnFocusIfNeeded() }
}

/// The shelf intentionally reaches the usable screen edges; avoid AppKit's
/// automatic margins for ordinary document windows.
@MainActor
private final class QSHistoryPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
