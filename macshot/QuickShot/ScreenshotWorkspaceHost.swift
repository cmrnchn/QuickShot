import Cocoa

@MainActor
enum QSScreenshotWorkspaceHost {
    static func wrap(_ editor: NSView, window: NSWindow) -> NSView {
        let root = NSView(frame: editor.frame)
        let shelf = QSClipboardShelfView(coordinator: QSCoordinator.shared)
        shelf.translatesAutoresizingMaskIntoConstraints = false
        editor.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(editor); root.addSubview(shelf)
        NSLayoutConstraint.activate([
            shelf.leadingAnchor.constraint(equalTo: root.leadingAnchor), shelf.trailingAnchor.constraint(equalTo: root.trailingAnchor), shelf.bottomAnchor.constraint(equalTo: root.bottomAnchor), shelf.heightAnchor.constraint(equalToConstant: 205),
            editor.leadingAnchor.constraint(equalTo: root.leadingAnchor), editor.trailingAnchor.constraint(equalTo: root.trailingAnchor), editor.topAnchor.constraint(equalTo: root.topAnchor), editor.bottomAnchor.constraint(equalTo: shelf.topAnchor)
        ])
        window.minSize.height = max(640, window.minSize.height)
        return root
    }
}
