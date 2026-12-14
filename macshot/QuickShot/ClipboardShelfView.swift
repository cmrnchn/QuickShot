import Cocoa
import ImageIO

@MainActor
final class QSClipboardShelfView: NSView, NSSearchFieldDelegate, NSDraggingSource {
    private let coordinator: QSCoordinator
    private let search = NSSearchField()
    private let row = NSView()
    private let scroll = NSScrollView()
    private let thumbnails = NSCache<NSString, NSImage>()
    private var cardViews: [String: QSClipboardCardView] = [:]
    private var thumbnailLoads = Set<String>()
    private var layingOutCards = false
    private var emptyNote: NSTextField?
    private var imageButtons: [(QSClipboardItem, NSButton)] = []
    private let types = NSSegmentedControl()
    private let expanded: Bool
    private var moreButton: QSButton?
    private let pinned = NSButton(checkboxWithTitle: "Pinned only", target: nil, action: nil)
    private let summary = QSUI.label("History", bold: true)
    private var displayed: [QSClipboardItem] = []
    private var selection = QSHistoryMultiSelect.empty
    private var laidOutFrames: [NSRect] = []
    private var gridColumns = 1
    private var pinToTop = true
    private var lastQuery = ""
    private var lastSegment = 0
    init(coordinator: QSCoordinator, expanded: Bool = false) {
        self.coordinator = coordinator; self.expanded = expanded; super.init(frame: .zero)
        search.placeholderString = "Search history…"; search.delegate = self
        pinned.target = self; pinned.action = #selector(refresh)
        search.controlSize = .regular
        search.font = .systemFont(ofSize: 13)
        search.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        types.segmentCount = QSHistoryLayout.gifSegment + 1; types.trackingMode = .selectOne
        for (index, title) in (["All", "Text", "Scripts", "JSON", "Links", "Pictures", "Files", "Screenshots", "GIFs"]).enumerated() { types.setLabel(title, forSegment: index) }
        types.controlSize = .small; types.font = .systemFont(ofSize: 12)
        types.selectedSegment = 0; types.target = self; types.action = #selector(refresh)
        pinned.controlSize = .small; pinned.font = .systemFont(ofSize: 11)
        summary.font = .systemFont(ofSize: expanded ? 22 : 13, weight: .semibold)
        let header = QSUI.stack(expanded ? [summary, search, types, pinned] : [search, types, pinned], vertical: false, spacing: 8)
        search.setContentHuggingPriority(.defaultLow, for: .horizontal)
        thumbnails.countLimit = 24; thumbnails.totalCostLimit = 16 * 1024 * 1024
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(visibleRegionChanged), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        scroll.drawsBackground = false; scroll.scrollerStyle = .overlay
        scroll.hasHorizontalScroller = !expanded; scroll.hasVerticalScroller = expanded; scroll.autohidesScrollers = true; scroll.documentView = row
        if expanded {
            scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
            scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 268).isActive = true
        } else {
            scroll.heightAnchor.constraint(equalToConstant: 140).isActive = true
        }
        let paste = QSButton("Paste") { [weak self] in self?.pasteVisible() }; paste.isPrimary = true
        let copy = QSButton("Copy") { [weak self] in self?.copy(nil) }
        let edit = QSButton("Open editor") { [weak self] in self?.openVisibleEditor() }
        let more = QSButton("More") { [weak self] in self?.showMore() }; moreButton = more
        for button in [paste, copy, edit, more] { button.widthAnchor.constraint(equalToConstant: 110).isActive = true; button.heightAnchor.constraint(equalToConstant: 32).isActive = true }
        let hint = QSUI.label(expanded ? "Click pastes    ⌘ click selects    ⇧ range    Drag out    Esc closes" : "← → Select    Return Paste    Esc Dismiss", size: 11); hint.textColor = .secondaryLabelColor
        let footer = QSUI.stack([paste, copy, edit, more, hint], vertical: false, spacing: 6)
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
        let segment = types.selectedSegment
        let kind = QSHistoryLayout.kindFilter(segment: segment)
        let gifIDs: Set<String> = segment == QSHistoryLayout.gifSegment
            ? Set(ScreenshotHistory.shared.entries.compactMap { $0.fileExtension.lowercased() == "gif" ? $0.id : nil })
            : []
        displayed = coordinator.items.filter {
            $0.matchesHistory(type: kind, query: query, pinnedOnly: pinned.state.isOn) &&
            QSHistoryLayout.matchesSegment(segment, captureID: $0.captureID, groupID: $0.groupID, isGIF: $0.captureID.map { gifIDs.contains($0) } ?? false)
        }
        if query != lastQuery || segment != lastSegment {
            lastQuery = query
            lastSegment = segment
            pinToTop = true
        }
        let pending = coordinator.pendingOCRCount
        let detail = "History · \(coordinator.items.count)" + (pending > 0 ? " · OCR \(pending) pending on device" : "") + (coordinator.failedOCRCount > 0 ? " · OCR unavailable for \(coordinator.failedOCRCount) image(s)" : "")
        summary.stringValue = expanded ? "History" : detail
        search.toolTip = detail
        let order = cards.map { $0.id.uuidString }
        if selection.focusID == nil { selection.focusID = itemForAction()?.id.uuidString; selection.anchorID = selection.focusID }
        selection = QSHistoryMultiSelect.reconcile(current: selection, idsInOrder: order)
        layoutVisibleCards()
    }
    /// Scroll frames are stored independently so they can be pasted and dragged as
    /// separate images, but they deliberately share one shelf card. The stitched
    /// capture has no `groupID`, so it remains a second, normal picture card.
    private var cards: [QSClipboardItem] {
        var seenGroups = Set<String>()
        return displayed.filter { item in
            guard let groupID = item.groupID else { return true }
            return seenGroups.insert(groupID).inserted
        }
    }
    private func itemsRepresented(by card: QSClipboardItem) -> [QSClipboardItem] {
        guard let groupID = card.groupID else { return [card] }
        // Filtering changes which card is visible, not the contents of a scroll
        // capture. Selecting it must always copy every saved viewport frame.
        let members = coordinator.items.filter { $0.groupID == groupID }
        return members.count > 1 ? members : [card]
    }
    private func itemsForSelection(_ ids: [String]) -> [QSClipboardItem] {
        ids.flatMap { id -> [QSClipboardItem] in
            guard let card = cards.first(where: { $0.id.uuidString == id }) else { return [] }
            return itemsRepresented(by: card)
        }
    }
    private func itemForAction() -> QSClipboardItem? {
        let visibleCards = cards
        guard let index = QSPastePolicy.visibleIndex(selectedID: coordinator.selected?.id, displayedIDs: visibleCards.map(\.id)), visibleCards.indices.contains(index) else { return nil }
        return visibleCards[index]
    }
    private func actionItems() -> [QSClipboardItem] {
        let ids = QSHistoryMultiSelect.copyIDs(selection, idsInOrder: cards.map(\.id.uuidString))
        let items = itemsForSelection(ids)
        return items.isEmpty ? (itemForAction().map(itemsRepresented(by:)) ?? []) : items
    }

    @objc func copy(_ sender: Any?) {
        coordinator.copyMany(actionItems())
    }

    private func pasteVisible(plain: Bool? = nil) {
        let chosen = actionItems()
        guard let first = chosen.first, coordinator.select(first) else { return }
        coordinator.pasteItems(chosen, plain: plain)
    }
    private func activate(_ item: QSClipboardItem, event: NSEvent) {
        let order = cards.map(\.id.uuidString)
        let id = item.id.uuidString
        let command = event.modifierFlags.contains(.command)
        let shift = event.modifierFlags.contains(.shift)
        if command && shift {
            selection = QSHistoryMultiSelect.addRange(current: selection, idsInOrder: order, id: id)
            _ = coordinator.select(item)
            refresh()
            return
        }
        if command {
            selection = QSHistoryMultiSelect.toggle(current: selection, idsInOrder: order, id: id)
            _ = coordinator.select(item)
            refresh()
            return
        }
        if shift {
            selection = QSHistoryMultiSelect.replaceRange(current: selection, idsInOrder: order, id: id)
            _ = coordinator.select(item)
            refresh()
            return
        }
        // The editor shelf selects. The history shelf pastes, including a whole multi-selection.
        guard expanded else {
            selection = QSHistoryMultiSelect(ids: [id], anchorID: id, focusID: id)
            _ = coordinator.select(item)
            refresh()
            return
        }
        let selectedIDs = QSHistoryMultiSelect.pullIDs(current: selection, idsInOrder: order, clickedID: id)
        let pulled = itemsForSelection(selectedIDs)
        selection = QSHistoryMultiSelect(ids: [id], anchorID: id, focusID: id)
        _ = coordinator.select(item)
        if pulled.count > 1 { coordinator.pasteItems(pulled, plain: nil) }
        else { coordinator.pasteSelected(item: item, plain: nil) }
    }
    private func beginDrag(_ item: QSClipboardItem, from card: NSView, event: NSEvent) {
        let order = cards.map(\.id.uuidString)
        let ids = QSHistoryMultiSelect.pullIDs(current: selection, idsInOrder: order, clickedID: item.id.uuidString)
        let items = itemsForSelection(ids)
        var dragItems: [NSDraggingItem] = []
        for (offset, dragged) in items.enumerated() {
            guard let writer = writers(for: dragged).first else { continue }
            let dragItem = NSDraggingItem(pasteboardWriter: writer)
            var frame = card.convert(card.bounds, to: self)
            frame.origin.x += CGFloat(offset) * 14
            frame.origin.y += CGFloat(offset) * 10
            dragItem.setDraggingFrame(frame, contents: (card as? NSButton)?.image ?? NSImage(size: frame.size))
            dragItems.append(dragItem)
        }
        guard !dragItems.isEmpty else { return }
        if expanded { coordinator.beginShelfDrag() }
        beginDraggingSession(with: dragItems, event: event, source: self)
    }
    private func writers(for item: QSClipboardItem) -> [NSPasteboardWriting] {
        if let captureID = item.captureID, let entry = ScreenshotHistory.shared.entries.first(where: { $0.id == captureID }) {
            return [ScreenshotHistory.shared.fileURL(for: entry) as NSURL]
        }
        if let url = coordinator.imageURL(for: item), let image = NSImage(contentsOf: url) { return [image] }
        if let data = item.imageData, let image = NSImage(data: data) { return [image] }
        if let text = item.text { return [text as NSString] }
        return item.files as [NSURL]
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        guard expanded else { return }
        coordinator.concealShelfForDrag()
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard expanded else { return }
        coordinator.endShelfDrag()
    }
    private func openVisibleEditor() {
        guard let item = itemForAction(), coordinator.select(item) else { return }
        coordinator.openSelectedEditor()
    }
    private func showMore() {
        guard let moreButton else { return }
        let menu = NSMenu()
        let visible = itemForAction()
        let titles = ["Copy", "Paste as Plain Text", "Copy text", "Save…", "Pin / Unpin", "Delete", "Workflows…"]
        for (index, title) in titles.enumerated() {
            let item = NSMenuItem(title: title, action: #selector(moreAction(_:)), keyEquivalent: "")
            item.target = self; item.tag = index
            item.isEnabled = index == 6 || visible != nil
            if index == 2 { item.isEnabled = (visible?.ocrText ?? visible?.text)?.isEmpty == false }
            menu.addItem(item)
        }
        menu.autoenablesItems = false
        coordinator.setShelfMenuTracking(true)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: moreButton.bounds.height + 4), in: moreButton)
        coordinator.setShelfMenuTracking(false)
    }
    @objc private func moreAction(_ sender: NSMenuItem) {
        if sender.tag == 6 { coordinator.showWorkflows(); return }
        guard let item = itemForAction() else { return }
        switch sender.tag {
        case 0: copy(sender)
        case 1: pasteVisible(plain: true)
        case 2: if coordinator.select(item) { coordinator.copyRecognizedText() }
        case 3: coordinator.save(item)
        case 4: if coordinator.select(item) { coordinator.togglePin() }
        case 5: if coordinator.select(item) { coordinator.deleteSelected() }
        default: break
        }
    }
    override func layout() { super.layout(); layoutVisibleCards() }
    @objc private func visibleRegionChanged() { layoutVisibleCards() }
    private func layoutVisibleCards() {
        if layingOutCards { return }
        layingOutCards = true
        defer { layingOutCards = false }
        let cardWidth = expanded ? QSTheme.shelfCardWidth : QSTheme.cardWidth
        let cardHeight = expanded ? QSTheme.shelfCardHeight : QSTheme.cardHeight
        let gap: CGFloat = 8
        let clip = scroll.contentView.bounds
        guard clip.width > 1, clip.height > 1 else { return }
        let visibleCards = cards
        let frames: [NSRect]
        let size: NSSize
        if expanded && !visibleCards.isEmpty {
            let local = QSHistoryLayout.cardFrames(count: visibleCards.count, card: NSSize(width: cardWidth, height: cardHeight), gap: gap, in: NSSize(width: clip.width, height: clip.height))
            gridColumns = QSHistoryLayout.columnCount(cardWidth: cardWidth, gap: gap, boundsWidth: clip.width)
            let rows = (visibleCards.count + gridColumns - 1) / gridColumns
            let contentHeight = CGFloat(rows) * cardHeight + CGFloat(max(rows - 1, 0)) * gap
            let docHeight = max(clip.height, contentHeight)
            size = NSSize(width: max(clip.width, CGFloat(gridColumns) * cardWidth + CGFloat(max(gridColumns - 1, 0)) * gap), height: docHeight)
            frames = local.map { NSRect(x: $0.minX, y: docHeight - $0.maxY, width: $0.width, height: $0.height) }
        } else {
            gridColumns = 1
            let contentWidth = visibleCards.isEmpty ? clip.width : CGFloat(visibleCards.count) * cardWidth + CGFloat(max(visibleCards.count - 1, 0)) * gap
            size = NSSize(width: max(contentWidth, clip.width), height: max(clip.height, cardHeight))
            frames = visibleCards.indices.map { index in
                NSRect(x: CGFloat(index) * (cardWidth + gap), y: max(0, (size.height - cardHeight) / 2), width: cardWidth, height: cardHeight)
            }
        }
        laidOutFrames = frames
        let wasAtTop = clip.minY >= row.frame.height - clip.height - 1
        if row.frame.size != size {
            if expanded && wasAtTop { pinToTop = true }
            row.setFrameSize(size)
        }
        if visibleCards.isEmpty {
            for view in cardViews.values { view.removeFromSuperview() }
            cardViews.removeAll(); imageButtons.removeAll()
            let message = search.stringValue.isEmpty ? "Copies and captures show up here." : "No matching items. Clear search or choose another filter."
            if emptyNote == nil {
                let note = QSUI.label(message, size: 13)
                note.textColor = .secondaryLabelColor
                row.addSubview(note); emptyNote = note
            }
            emptyNote?.stringValue = message
            emptyNote?.frame = NSRect(x: 0, y: (size.height - 22) / 2, width: min(clip.width, 640), height: 22)
            return
        }
        emptyNote?.removeFromSuperview(); emptyNote = nil
        let visible = clip.insetBy(dx: -(cardWidth + gap), dy: -(cardHeight))
        let group = selection.ids.count > 1
        var groupCounts: [String: Int] = [:]
        for item in coordinator.items {
            if let groupID = item.groupID { groupCounts[groupID, default: 0] += 1 }
        }
        let activeID = itemForAction()?.id
        var seen = Set<String>()
        imageButtons.removeAll()
        for (index, item) in visibleCards.enumerated() {
            guard index < frames.count else { continue }
            let frame = frames[index]
            guard frame.intersects(visible) else { continue }
            let id = item.id.uuidString
            seen.insert(id)
            let card = cardViews[id] ?? makeCard(item)
            cardViews[id] = card
            if card.superview == nil { row.addSubview(card) }
            let marked = selection.ids.isEmpty ? activeID == item.id : selection.ids.contains(id)
            let scrollCount = item.groupID.flatMap { groupCounts[$0] } ?? 0
            let history = item.captureID.flatMap { id in ScreenshotHistory.shared.entries.first { $0.id == id } }
            let mark = QSCaptureMark.shelf(groupCount: scrollCount, fileExtension: history?.fileExtension,
                                           captureKind: history?.captureKind, isCapture: item.captureID != nil || item.groupID != nil)
            card.apply(item: item, selected: marked, inGroup: (group && selection.ids.contains(id)) || scrollCount > 1, mark: mark)
            card.frame = frame
            if item.kind == .image || item.imageData != nil || item.imageFile != nil { imageButtons.append((item, card)) }
        }
        for (id, view) in cardViews where !seen.contains(id) {
            view.removeFromSuperview(); cardViews.removeValue(forKey: id)
        }
        updateVisibleThumbnails()
        guard expanded, pinToTop else { return }
        pinToTop = false
        let top = max(0, size.height - clip.height)
        guard abs(scroll.contentView.bounds.origin.y - top) > 1 else { return }
        layingOutCards = false
        scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.origin.x, y: top))
        scroll.reflectScrolledClipView(scroll.contentView)
        layoutVisibleCards()
    }
    private func makeCard(_ item: QSClipboardItem) -> QSClipboardCardView {
        let id = item.id
        return QSClipboardCardView(item: item, selected: false, large: expanded, inGroup: false, primary: { [weak self] event in
            guard let current = self?.cards.first(where: { $0.id == id }) else { return }
            self?.activate(current, event: event)
        }, drag: { [weak self] event in
            guard let self, let current = self.cards.first(where: { $0.id == id }), let card = self.cardViews[id.uuidString] else { return }
            self.beginDrag(current, from: card, event: event)
        })
    }
    private func revealFocus() {
        guard let id = selection.focusID, let index = cards.firstIndex(where: { $0.id.uuidString == id }), index < laidOutFrames.count else { return }
        row.scrollToVisible(laidOutFrames[index])
    }
    private func updateVisibleThumbnails() {
        let nearVisible = scroll.contentView.bounds.insetBy(dx: -400, dy: expanded ? -400 : 0)
        for (item, button) in imageButtons {
            guard button.frame.intersects(nearVisible) else { if button.image != nil { button.image = nil }; continue }
            let key = (item.id.uuidString + (expanded ? "-large" : "-small")) as NSString
            if let image = thumbnails.object(forKey: key) { if button.image == nil { button.image = image }; continue }
            let token = key as String
            guard thumbnailLoads.insert(token).inserted else { continue }
            let url = coordinator.imageURL(for: item)
            let inline = url == nil ? item.imageData : nil
            let pixels: CGFloat = expanded ? 640 : 240
            Task.detached(priority: .userInitiated) { [weak self, weak button] in
                let thumbnail = QSClipboardShelfView.thumbnail(url: url, data: inline, maxPixel: pixels)
                await MainActor.run { [weak self, weak button] in
                    guard let self else { return }
                    self.thumbnailLoads.remove(token)
                    guard let thumbnail, let button else { return }
                    let image = NSImage(cgImage: thumbnail, size: NSSize(width: thumbnail.width, height: thumbnail.height))
                    self.thumbnails.setObject(image, forKey: key, cost: thumbnail.width * thumbnail.height * 4)
                    button.image = image
                    button.imagePosition = .imageAbove
                    button.imageScaling = .scaleProportionallyDown
                }
            }
        }
    }
    nonisolated static func thumbnail(url: URL?, data: Data?, maxPixel: CGFloat) -> CGImage? {
        let source: CGImageSource?
        if let url {
            source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        } else if let data {
            source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        } else { return nil }
        guard let source else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel, kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "c" {
            copy(nil)
            return
        }
        if event.keyCode == 53 { window?.close(); return }
        if event.keyCode == 36 { pasteVisible(); return }
        if event.keyCode == 123 || event.keyCode == 124 || event.keyCode == 125 || event.keyCode == 126 {
            let order = cards.map(\.id.uuidString)
            let columns = expanded ? max(gridColumns, 1) : 1
            let delta: Int
            switch event.keyCode {
            case 123: delta = -1
            case 124: delta = 1
            case 126: delta = -columns
            default: delta = columns
            }
            selection = QSHistoryMultiSelect.step(current: selection, idsInOrder: order, delta: delta, extend: event.modifierFlags.contains(.shift))
            if let id = selection.focusID, let item = cards.first(where: { $0.id.uuidString == id }) { _ = coordinator.select(item) }
            refresh(); revealFocus(); return
        }
        super.keyDown(with: event)
    }
}
private extension NSControl.StateValue { var isOn: Bool { self == .on } }
