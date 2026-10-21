import Cocoa

@MainActor
enum QSScreenshotWorkspaceHost {
    static let sidebarWidth: CGFloat = 264

    static func wrap(_ editor: NSView, window: NSWindow) -> NSView {
        let root = NSView(frame: editor.frame)
        root.wantsLayer = true
        root.layer?.backgroundColor = QuickShotTheme.main.cgColor
        let shelf = QSClipboardShelfView(coordinator: QSCoordinator.shared)
        shelf.translatesAutoresizingMaskIntoConstraints = false
        editor.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(editor); root.addSubview(shelf)
        NSLayoutConstraint.activate([
            shelf.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            shelf.topAnchor.constraint(equalTo: root.topAnchor),
            shelf.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            shelf.widthAnchor.constraint(equalToConstant: sidebarWidth),

            editor.leadingAnchor.constraint(equalTo: shelf.trailingAnchor),
            editor.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            editor.topAnchor.constraint(equalTo: root.topAnchor),
            editor.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
        window.minSize = NSSize(width: max(1080, window.minSize.width), height: max(680, window.minSize.height))
        return root
    }
}
