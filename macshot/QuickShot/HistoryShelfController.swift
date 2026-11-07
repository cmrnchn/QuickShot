import Cocoa

@MainActor
final class QSHistoryShelfController: NSWindowController, NSWindowDelegate {
    init(coordinator: QSCoordinator) {
        let frame = QSHistoryLayout.frame(in: NSScreen.preferredVisibleFrame)
        let window = QSHistoryPanel(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.title = "QuickShot · Clipboard History"; window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false; window.level = .floating
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        super.init(window: window); window.delegate = self
        let root = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        root.material = .hudWindow
        root.blendingMode = .behindWindow
        root.state = .active
        root.wantsLayer = true
        root.layer?.cornerRadius = QSTheme.panelRadius
        root.layer?.masksToBounds = true
        root.layer?.borderWidth = 0.5
        root.layer?.borderColor = NSColor.white.withAlphaComponent(0.3).cgColor
        let shelf = QSClipboardShelfView(coordinator: coordinator, expanded: true)
        window.initialFirstResponder = shelf
        let body = QSUI.stack([shelf], spacing: 0)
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

/// A compact borderless panel that still accepts search and keyboard navigation.
@MainActor
private final class QSHistoryPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
