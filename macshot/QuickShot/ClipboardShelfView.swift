import Cocoa
import ImageIO

@MainActor
final class QSClipboardShelfView: NSView, NSSearchFieldDelegate {
    private let coordinator: QSCoordinator
    private let search = NSSearchField()
    private let cards = NSStackView()
    private let scroll = NSScrollView()
    private let thumbnails = NSCache<NSString, NSImage>()
    private var imageButtons: [(QSClipboardItem, NSButton)] = []
    private let types = NSSegmentedControl()
    private let expanded: Bool
    private var copyTextButton: QSButton?
    private let pinned = NSButton(checkboxWithTitle: "Pinned only", target: nil, action: nil)
    private let summary = QSUI.label("Clipboard shelf", bold: true)
    private var displayed: [QSClipboardItem] = []
    init(coordinator: QSCoordinator, expanded: Bool = false) {
        self.coordinator = coordinator; self.expanded = expanded; super.init(frame: .zero)
        search.placeholderString = "Search clipboard…"; search.delegate = self
        pinned.target = self; pinned.action = #selector(refresh)
        let header = QSUI.stack([summary, search, pinned], vertical: false)
        search.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
        types.segmentCount = QSKind.allCases.count + 1; types.trackingMode = .selectOne
        for (index, title) in (["All", "Text", "Scripts", "JSON", "Links", "Images", "Files"]).enumerated() { types.setLabel(title, forSegment: index) }
        types.selectedSegment = 0; types.target = self; types.action = #selector(refresh)
        cards.orientation = .horizontal; cards.alignment = .centerY; cards.spacing = 10
        thumbnails.countLimit = 24; thumbnails.totalCostLimit = 16 * 1024 * 1024
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(updateVisibleThumbnails), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true; scroll.documentView = cards
        cards.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([cards.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor), cards.topAnchor.constraint(equalTo: scroll.contentView.topAnchor), cards.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor)])
        scroll.heightAnchor.constraint(equalToConstant: expanded ? 246 : 130).isActive = true
        let copyText = QSButton("Copy text") { [weak coordinator] in coordinator?.copyRecognizedText() }
        copyTextButton = copyText
        let actions = QSUI.stack([
            QSButton("Copy", symbol: "doc.on.doc") { [weak coordinator] in if let item = coordinator?.selected { coordinator?.copy(item) } },
            QSButton("Paste", symbol: "doc.on.clipboard") { [weak coordinator] in coordinator?.pasteSelected() },
            QSButton("Open editor", symbol: "pencil") { [weak coordinator] in coordinator?.openSelectedEditor() },
            copyText,
            QSButton("Save…") { [weak coordinator] in if let item = coordinator?.selected { coordinator?.save(item) } },
            QSButton("Pin / Unpin", symbol: "pin") { [weak coordinator] in coordinator?.togglePin() },
            QSButton("Delete", symbol: "trash") { [weak coordinator] in coordinator?.deleteSelected() },
            QSButton("Workflows…", symbol: "arrow.triangle.branch") { [weak coordinator] in coordinator?.showWorkflows() }
        ], vertical: false)
        let s = QSUI.stack([header, types, scroll, actions], spacing: 8)
        header.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true; scroll.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true
        QSUI.pin(s, to: self, inset: 12)
        coordinator.shelves.add(self); refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func controlTextDidChange(_ obj: Notification) { refresh() }
    @objc func refresh() {
        copyTextButton?.isEnabled = (coordinator.selected?.ocrText ?? coordinator.selected?.text)?.isEmpty == false
        let query = search.stringValue
        let index = types.selectedSegment - 1
        let kind = QSKind.allCases.indices.contains(index) ? QSKind.allCases[index] : nil
        displayed = coordinator.items.filter { $0.matchesHistory(type: kind, query: query, pinnedOnly: pinned.state.isOn) }
        let pending = coordinator.pendingOCRCount
        summary.stringValue = "Clipboard · \(coordinator.items.count)" + (pending > 0 ? " · OCR \(pending) pending on device" : "") + (coordinator.failedOCRCount > 0 ? " · OCR unavailable for \(coordinator.failedOCRCount) image(s)" : "")
        imageButtons.removeAll()
        for view in cards.arrangedSubviews { cards.removeArrangedSubview(view); view.removeFromSuperview() }
        for item in displayed {
            let preview = item.kind == .image ? (item.ocrText?.isEmpty == false ? "Text recognized locally" : "Screenshot / image") : String((item.text ?? item.title).prefix(expanded ? 260 : 100))
            let title = "\(item.pinned ? "Pinned · " : "")\(item.kind.rawValue.uppercased())\n\(preview)\n\(item.source)"
            let button = QSButton(title) { [weak coordinator] in coordinator?.select(item) }
            button.bezelStyle = .regularSquare; button.cell?.wraps = true; button.font = .systemFont(ofSize: 12)
            button.setButtonType(.toggle); button.state = coordinator.selected?.id == item.id ? .on : .off
            button.lineBreakMode = .byTruncatingTail; button.widthAnchor.constraint(equalToConstant: expanded ? 300 : 200).isActive = true; button.heightAnchor.constraint(equalToConstant: expanded ? 230 : 118).isActive = true
            if item.imageData != nil { button.imagePosition = .imageAbove; button.imageScaling = .scaleProportionallyDown; imageButtons.append((item, button)) }
            cards.addArrangedSubview(button)
        }
        needsLayout = true
    }
    override func layout() { super.layout(); updateVisibleThumbnails() }
    @objc private func updateVisibleThumbnails() {
        let nearVisible = scroll.contentView.bounds.insetBy(dx: -620, dy: 0)
        for (item, button) in imageButtons {
            guard button.frame.intersects(nearVisible) else { if button.image != nil { button.image = nil }; continue }
            if button.image != nil { continue }
            let key = (item.hash + (expanded ? "-large" : "-small")) as NSString
            if let image = thumbnails.object(forKey: key) { button.image = image; continue }
            autoreleasepool {
                guard let data = item.imageData,
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: expanded ? 600 : 200, kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return }
                let width = CGFloat(thumbnail.width), height = CGFloat(thumbnail.height)
                let scale = min((expanded ? 276 : 176) / width, (expanded ? 166 : 64) / height)
                let image = NSImage(cgImage: thumbnail, size: NSSize(width: width * scale, height: height * scale))
                thumbnails.setObject(image, forKey: key, cost: thumbnail.width * thumbnail.height * 4)
                button.image = image
            }
            button.imagePosition = .imageAbove; button.imageScaling = .scaleProportionallyDown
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
