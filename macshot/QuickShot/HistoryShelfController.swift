import Cocoa

@MainActor
final class QSHistoryShelfController: NSWindowController, NSWindowDelegate {
    private var localClicks: Any?
    private var globalClicks: Any?
    private var menuTracking = false
    private var dragging = false
    private var closing = false
    private var resignObserver: NSObjectProtocol?
    init(coordinator: QSCoordinator) {
        let frame = QSHistoryLayout.frame(in: NSScreen.preferredVisibleFrame)
        let window = QSHistoryPanel(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.title = "QuickShot · History"; window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false; window.level = .floating
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = false
        super.init(window: window); window.delegate = self
        let root = QSLinenSurface(frame: NSRect(origin: .zero, size: frame.size))
        let shelf = QSClipboardShelfView(coordinator: coordinator, expanded: true)
        window.contentView = root
        QSUI.pin(shelf, to: root)
        window.initialFirstResponder = shelf
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func present() {
        closing = false
        dragging = false
        guard let window else { return }
        window.ignoresMouseEvents = false
        window.alphaValue = 1
        window.setFrame(QSHistoryLayout.frame(in: NSScreen.preferredVisibleFrame), display: false)
        window.contentView?.layoutSubtreeIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if let shelf = window.initialFirstResponder as? QSClipboardShelfView {
            window.makeFirstResponder(shelf)
            shelf.refresh()
        }
        window.displayIfNeeded()
        installOutsideClickMonitors()
    }
    func setMenuTracking(_ tracking: Bool) { menuTracking = tracking }
    func beginDrag() { dragging = true }
    /// The shelf stays alive as the drag source, but it must not cover the drop target.
    func concealForDrag() {
        window?.ignoresMouseEvents = true
        window?.alphaValue = 0
    }
    func finishDrag() {
        dragging = false
        window?.ignoresMouseEvents = false
        window?.alphaValue = 1
        close()
    }
    func windowWillClose(_ notification: Notification) {
        removeOutsideClickMonitors()
        (NSApp.delegate as? AppDelegate)?.returnFocusIfNeeded()
    }
    private func installOutsideClickMonitors() {
        removeOutsideClickMonitors()
        localClicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.closeIfClickIsOutside(event)
            return event
        }
        globalClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.closeIfClickIsOutside(nil)
        }
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.menuTracking, !self.dragging, NSApp.modalWindow == nil else { return }
                self.dismissFromOutside()
            }
        }
    }
    private func removeOutsideClickMonitors() {
        if let localClicks { NSEvent.removeMonitor(localClicks); self.localClicks = nil }
        if let globalClicks { NSEvent.removeMonitor(globalClicks); self.globalClicks = nil }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver); self.resignObserver = nil }
    }
    private func closeIfClickIsOutside(_ event: NSEvent?) {
        guard let window, window.isVisible else { return }
        let inside: Bool
        if let event, let eventWindow = event.window {
            if String(describing: type(of: eventWindow)).contains("Menu") { return }
            inside = window.frame.contains(eventWindow.convertPoint(toScreen: event.locationInWindow))
        } else {
            inside = window.frame.contains(NSEvent.mouseLocation)
        }
        guard QSHistoryLayout.shouldClose(clickInside: inside, menuTracking: menuTracking, modal: NSApp.modalWindow != nil, dragging: dragging) else { return }
        dismissFromOutside()
    }
    private func dismissFromOutside() {
        guard !closing, window?.isVisible == true else { return }
        closing = true
        close()
    }
}

/// Linen panel surface. Layer colors follow the appearance because `linen` is a dynamic color.
@MainActor
final class QSLinenSurface: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        super.updateLayer()
        layer?.backgroundColor = QSTheme.linen.cgColor
        layer?.cornerRadius = QSTheme.panelRadius
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = QSTheme.hairline.cgColor
    }
}

/// A compact borderless panel that still accepts search and keyboard navigation.
@MainActor
private final class QSHistoryPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
