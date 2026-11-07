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
    private var moreButton: QSButton?
    private let pinned = NSButton(checkboxWithTitle: "Pinned only", target: nil, action: nil)
    private let summary = QSUI.label("Clipboard shelf", bold: true)
    private var displayed: [QSClipboardItem] = []
    init(coordinator: QSCoordinator, expanded: Bool = false) {
        self.coordinator = coordinator; self.expanded = expanded; super.init(frame: .zero)
        search.placeholderString = "Search clipboard…"; search.delegate = self
        pinned.target = self; pinned.action = #selector(refresh)
        search.controlSize = .regular
        search.font = .systemFont(ofSize: 13)
        search.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        types.segmentCount = QSKind.allCases.count + 1; types.trackingMode = .selectOne
        for (index, title) in (["All", "Text", "Scripts", "JSON", "Links", "Images", "Files"]).enumerated() { types.setLabel(title, forSegment: index) }
        types.controlSize = .small; types.font = .systemFont(ofSize: 12)
        types.selectedSegment = 0; types.target = self; types.action = #selector(refresh)
        pinned.controlSize = .small; pinned.font = .systemFont(ofSize: 11)
        let header = QSUI.stack([search, types, pinned], vertical: false, spacing: 6)
        search.setContentHuggingPriority(.defaultLow, for: .horizontal)
        cards.orientation = .horizontal; cards.alignment = .centerY; cards.spacing = 6
        thumbnails.countLimit = 24; thumbnails.totalCostLimit = 16 * 1024 * 1024
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(updateVisibleThumbnails), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        scroll.drawsBackground = false; scroll.scrollerStyle = .overlay
        scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true; scroll.documentView = cards
        cards.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([cards.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor), cards.topAnchor.constraint(equalTo: scroll.contentView.topAnchor), cards.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor)])
        scroll.heightAnchor.constraint(equalToConstant: 140).isActive = true
        let paste = QSButton("Paste") { [weak coordinator] in coordinator?.pasteSelected() }; paste.isPrimary = true
        let edit = QSButton("Open editor") { [weak coordinator] in coordinator?.openSelectedEditor() }
        let more = QSButton("More") { [weak self] in self?.showMore() }; moreButton = more
        for button in [paste, edit, more] { button.widthAnchor.constraint(equalToConstant: 110).isActive = true; button.heightAnchor.constraint(equalToConstant: 32).isActive = true }
        let hint = QSUI.label("← → Select    Return Paste    Esc Dismiss", size: 11); hint.textColor = .secondaryLabelColor
        let footer = QSUI.stack([paste, edit, more, hint], vertical: false, spacing: 6)
        let content = QSUI.stack([header, scroll, footer], spacing: 6)
        for row in [header, footer] { row.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        scroll.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        QSUI.pin(content, to: self, inset: 14)
        coordinator.shelves.add(self); refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func controlTextDidChange(_ obj: Notification) { refresh() }
    @objc func refresh() {
        let query = search.stringValue
        let index = types.selectedSegment - 1
        let kind = QSKind.allCases.indices.contains(index) ? QSKind.allCases[index] : nil
        displayed = coordinator.items.filter { $0.matchesHistory(type: kind, query: query, pinnedOnly: pinned.state.isOn) }
        let pending = coordinator.pendingOCRCount
        summary.stringValue = "Clipboard · \(coordinator.items.count)" + (pending > 0 ? " · OCR \(pending) pending on device" : "") + (coordinator.failedOCRCount > 0 ? " · OCR unavailable for \(coordinator.failedOCRCount) image(s)" : "")
        search.toolTip = summary.stringValue
        imageButtons.removeAll()
        for view in cards.arrangedSubviews { cards.removeArrangedSubview(view); view.removeFromSuperview() }
        for item in displayed {
            let button = QSClipboardCardView(item: item, selected: coordinator.selected?.id == item.id) { [weak coordinator] in coordinator?.select(item) }
            if item.imageData != nil { imageButtons.append((item, button)) }
            cards.addArrangedSubview(button)
        }
        if displayed.isEmpty {
            let message = QSUI.label(query.isEmpty ? "Your clipboard starts here. Copy something, then press ⌘⇧V." : "No matching items. Clear search or choose another filter.", size: 13)
            message.textColor = .secondaryLabelColor
            cards.addArrangedSubview(message)
        }
        needsLayout = true
    }
    private func showMore() {
        guard let moreButton else { return }
        let menu = NSMenu()
        let titles = ["Copy", "Copy text", "Save…", "Pin / Unpin", "Delete", "Workflows…"]
        for (index, title) in titles.enumerated() {
            let item = NSMenuItem(title: title, action: #selector(moreAction(_:)), keyEquivalent: "")
            item.target = self; item.tag = index
            item.isEnabled = index == 5 || coordinator.selected != nil
            if index == 1 { item.isEnabled = (coordinator.selected?.ocrText ?? coordinator.selected?.text)?.isEmpty == false }
            menu.addItem(item)
        }
        menu.autoenablesItems = false
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: moreButton.bounds.height + 4), in: moreButton)
    }
    @objc private func moreAction(_ sender: NSMenuItem) {
        switch sender.tag {
        case 0: if let item = coordinator.selected { coordinator.copy(item) }
        case 1: coordinator.copyRecognizedText()
        case 2: if let item = coordinator.selected { coordinator.save(item) }
        case 3: coordinator.togglePin()
        case 4: coordinator.deleteSelected()
        case 5: coordinator.showWorkflows()
        default: break
        }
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
                let scale = min(174 / width, 64 / height)
                let image = NSImage(cgImage: thumbnail, size: NSSize(width: width * scale, height: height * scale))
                thumbnails.setObject(image, forKey: key, cost: thumbnail.width * thumbnail.height * 4)
                button.image = image
            }
            button.imagePosition = .imageAbove; button.imageScaling = .scaleProportionallyDown
        }
    }
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { window?.close(); return }
        if event.keyCode == 36 { coordinator.pasteSelected(); return }
        if event.keyCode == 123 || event.keyCode == 124 || event.keyCode == 125 || event.keyCode == 126 {
            let current = displayed.firstIndex { $0.id == coordinator.selected?.id } ?? 0
            let index = min(max(0, current + ((event.keyCode == 123 || event.keyCode == 126) ? -1 : 1)), displayed.count - 1)
            if displayed.indices.contains(index) { coordinator.select(displayed[index]) }; return
        }
        super.keyDown(with: event)
    }
}
private extension NSControl.StateValue { var isOn: Bool { self == .on } }
