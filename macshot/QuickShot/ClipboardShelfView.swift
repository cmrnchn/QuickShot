import Cocoa
import ImageIO

@MainActor
final class QSClipboardShelfView: NSView, NSSearchFieldDelegate {
    private let coordinator: QSCoordinator
    private let search = NSSearchField()
    private let cards = NSStackView()
    private let pinned = NSButton(checkboxWithTitle: "Pinned only", target: nil, action: nil)
    private let summary = QSUI.label("Clipboard shelf", bold: true)
    private var displayed: [QSClipboardItem] = []
    init(coordinator: QSCoordinator) {
        self.coordinator = coordinator; super.init(frame: .zero)
        search.placeholderString = "Search clipboard…"; search.delegate = self
        pinned.target = self; pinned.action = #selector(refresh)
        let header = QSUI.stack([summary, search, pinned], vertical: false)
        search.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
        cards.orientation = .horizontal; cards.alignment = .centerY; cards.spacing = 10
        let scroll = NSScrollView(); scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true; scroll.documentView = cards
        cards.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([cards.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor), cards.topAnchor.constraint(equalTo: scroll.contentView.topAnchor), cards.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor)])
        scroll.heightAnchor.constraint(equalToConstant: 130).isActive = true
        let actions = QSUI.stack([
            QSButton("Copy", symbol: "doc.on.doc") { [weak coordinator] in if let item = coordinator?.selected { coordinator?.copy(item) } },
            QSButton("Paste", symbol: "doc.on.clipboard") { [weak coordinator] in coordinator?.pasteSelected() },
            QSButton("Pin / Unpin", symbol: "pin") { [weak coordinator] in coordinator?.togglePin() },
            QSButton("Delete", symbol: "trash") { [weak coordinator] in coordinator?.deleteSelected() },
            QSButton("Workflows…", symbol: "arrow.triangle.branch") { [weak coordinator] in coordinator?.showWorkflows() }
        ], vertical: false)
        let s = QSUI.stack([header, scroll, actions], spacing: 8)
        header.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true; scroll.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true
        QSUI.pin(s, to: self, inset: 12)
        coordinator.shelves.add(self); refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func controlTextDidChange(_ obj: Notification) { refresh() }
    @objc func refresh() {
        let query = search.stringValue.lowercased()
        displayed = coordinator.items.filter { (!pinned.state.isOn || $0.pinned) && (query.isEmpty || ($0.title + " " + ($0.text ?? "") + " " + $0.source).lowercased().contains(query)) }
        summary.stringValue = "Clipboard · \(coordinator.items.count)"
        for view in cards.arrangedSubviews { cards.removeArrangedSubview(view); view.removeFromSuperview() }
        for item in displayed {
            let title = "\(item.pinned ? "Pinned · " : "")\(item.kind.rawValue.uppercased())\n\(item.title)\n\(item.source)"
            let button = QSButton(title) { [weak coordinator] in coordinator?.select(item) }
            button.bezelStyle = .regularSquare; button.cell?.wraps = true; button.font = .systemFont(ofSize: 12)
            button.setButtonType(.toggle); button.state = coordinator.selected?.id == item.id ? .on : .off
            button.lineBreakMode = .byTruncatingTail; button.widthAnchor.constraint(equalToConstant: 200).isActive = true; button.heightAnchor.constraint(equalToConstant: 118).isActive = true
            if let data = item.imageData, let source = CGImageSourceCreateWithData(data as CFData, nil), let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 200, kCGImageSourceShouldCacheImmediately: true] as CFDictionary) {
                let image = NSImage(cgImage: thumbnail, size: NSSize(width: CGFloat(thumbnail.width) / 2, height: CGFloat(thumbnail.height) / 2))
                button.image = image; button.imagePosition = .imageAbove; button.imageScaling = .scaleProportionallyDown
            }
            cards.addArrangedSubview(button)
        }
    }
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { window?.performClose(nil); return }
        if event.keyCode == 36 { coordinator.pasteSelected(); return }
        if event.keyCode == 123 || event.keyCode == 124 {
            let current = displayed.firstIndex { $0.id == coordinator.selected?.id } ?? 0
            let index = min(max(0, current + (event.keyCode == 123 ? -1 : 1)), displayed.count - 1)
            if displayed.indices.contains(index) { coordinator.select(displayed[index]) }; return
        }
        super.keyDown(with: event)
    }
}
private extension NSControl.StateValue { var isOn: Bool { self == .on } }
