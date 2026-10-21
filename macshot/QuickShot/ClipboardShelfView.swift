import Cocoa
import ImageIO

@MainActor
final class QSClipboardShelfView: NSView, NSSearchFieldDelegate {
    private enum Filter: CaseIterable, Equatable {
        case all, pinned, images, text

        var title: String {
            switch self {
            case .all: return "All"
            case .pinned: return "Pinned"
            case .images: return "Images"
            case .text: return "Text"
            }
        }
    }

    private let coordinator: QSCoordinator
    private let search = NSSearchField()
    private let rows = NSStackView()
    private let summary = QSUI.label("Clipboard", bold: true)
    private let filters = NSStackView()
    private var filterButtons: [Filter: NSButton] = [:]
    private var activeFilter: Filter = .all
    private var displayed: [QSClipboardItem] = []
    init(coordinator: QSCoordinator) {
        self.coordinator = coordinator
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = QuickShotTheme.sidebar.cgColor

        summary.font = QuickShotTheme.Font.title
        summary.textColor = QuickShotTheme.primaryText

        let toggle = iconButton("sidebar.left", label: "Hide sidebar") {}
        let edit = iconButton("square.and.pencil", label: "New capture") { [weak self] in
            self?.window?.orderOut(nil)
            (NSApp.delegate as? AppDelegate)?.perform(NSSelectorFromString("captureScreen"))
        }
        let titleRow = NSStackView(views: [summary, NSView(), toggle, edit])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 6

        search.placeholderString = "Search clipboard"
        search.delegate = self
        search.wantsLayer = true
        search.layer?.cornerRadius = 10
        search.font = QuickShotTheme.Font.body
        search.translatesAutoresizingMaskIntoConstraints = false
        search.heightAnchor.constraint(equalToConstant: 32).isActive = true
        search.toolTip = "Search clipboard"

        filters.orientation = .horizontal
        filters.alignment = .centerY
        filters.spacing = 6
        for filter in Filter.allCases {
            let button = chip(filter.title, selected: filter == activeFilter)
            button.target = self
            button.action = #selector(filterClicked(_:))
            button.tag = Filter.allCases.firstIndex(of: filter) ?? 0
            filters.addArrangedSubview(button)
            filterButtons[filter] = button
        }

        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 6
        rows.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.documentView = rows
        NSLayoutConstraint.activate([
            rows.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            rows.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
        ])

        let actions = NSStackView(views: [
            iconButton("doc.on.doc", label: "Copy") { [weak coordinator] in if let item = coordinator?.selected { coordinator?.copy(item) } },
            iconButton("doc.on.clipboard", label: "Paste") { [weak coordinator] in coordinator?.pasteSelected() },
            iconButton("pin", label: "Pin item") { [weak coordinator] in coordinator?.togglePin() },
            iconButton("trash", label: "Delete") { [weak coordinator] in coordinator?.deleteSelected() },
            iconButton("point.3.connected.trianglepath.dotted", label: "Workflows") { [weak coordinator] in coordinator?.showWorkflows() }
        ])
        actions.orientation = .horizontal
        actions.distribution = .equalSpacing
        actions.alignment = .centerY

        let settings = QSButton("Settings", symbol: "gearshape") { [weak coordinator] in coordinator?.showSettings() }
        settings.alignment = .left

        let storage = QSUI.label("Stored on this Mac", size: 11)
        storage.textColor = QuickShotTheme.secondaryText

        let stack = NSStackView(views: [titleRow, search, filters, scroll, actions, settings, storage])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 12, bottom: 12, right: 12)
        for child in stack.arrangedSubviews { child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        QSUI.pin(stack, to: self)
        coordinator.shelves.add(self); refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func controlTextDidChange(_ obj: Notification) { refresh() }
    @objc func refresh() {
        let query = search.stringValue.lowercased()
        displayed = coordinator.items.filter { item in
            let matchesFilter: Bool
            switch activeFilter {
            case .all: matchesFilter = true
            case .pinned: matchesFilter = item.pinned
            case .images: matchesFilter = item.kind == .image
            case .text: matchesFilter = item.kind != .image
            }
            return matchesFilter && (query.isEmpty || (item.title + " " + (item.text ?? "") + " " + item.source).lowercased().contains(query))
        }
        summary.stringValue = "Clipboard · \(coordinator.items.count)"
        for view in rows.arrangedSubviews { rows.removeArrangedSubview(view); view.removeFromSuperview() }
        for item in displayed {
            let row = QSClipboardRowView(item: item, selected: coordinator.selected?.id == item.id) { [weak coordinator] in
                coordinator?.select(item)
            }
            row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            rows.addArrangedSubview(row)
        }
    }

    @objc private func filterClicked(_ sender: NSButton) {
        let all = Filter.allCases
        guard all.indices.contains(sender.tag) else { return }
        activeFilter = all[sender.tag]
        for filter in all {
            let selected = filter == activeFilter
            filterButtons[filter]?.state = selected ? .on : .off
            filterButtons[filter]?.layer?.backgroundColor = (selected ? QuickShotTheme.selected : QuickShotTheme.composer).cgColor
            filterButtons[filter]?.contentTintColor = selected ? QuickShotTheme.accent : QuickShotTheme.secondaryText
        }
        refresh()
    }

    private func chip(_ title: String, selected: Bool) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.setButtonType(.toggle)
        button.state = selected ? .on : .off
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.font = QuickShotTheme.Font.meta
        button.contentTintColor = selected ? QuickShotTheme.accent : QuickShotTheme.secondaryText
        button.wantsLayer = true
        button.layer?.backgroundColor = (selected ? QuickShotTheme.selected : QuickShotTheme.composer).cgColor
        button.layer?.cornerRadius = 14
        button.layer?.borderWidth = 1
        button.layer?.borderColor = QuickShotTheme.controlLine.cgColor
        button.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return button
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> QSButton {
        let button = QSButton("", symbol: symbol, handler: action)
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.widthAnchor.constraint(equalToConstant: 32).isActive = true
        button.heightAnchor.constraint(equalToConstant: 32).isActive = true
        return button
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

@MainActor
private final class QSClipboardRowView: NSControl {
    private let item: QSClipboardItem
    private let handler: () -> Void
    private let titleLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let tile = NSView()
    private let pinView = NSImageView()
    private var trackingArea: NSTrackingArea?
    private var hovering = false { didSet { updateChrome() } }
    private let selected: Bool
    private let accessibilitySummary: String

    init(item: QSClipboardItem, selected: Bool, handler: @escaping () -> Void) {
        self.item = item
        self.selected = selected
        self.handler = handler
        self.accessibilitySummary = "\(item.title), \(item.kind.rawValue), from \(item.source), \(Self.relativeDate(item.date))\(item.pinned ? ", pinned" : "")"
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = QuickShotTheme.Radius.row

        tile.wantsLayer = true
        tile.layer?.backgroundColor = QuickShotTheme.composer.cgColor
        tile.layer?.cornerRadius = QuickShotTheme.Radius.tile
        tile.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tile)

        if let image = thumbnail(for: item) {
            let imageView = NSImageView(image: image)
            imageView.imageScaling = .scaleProportionallyUpOrDown
            imageView.translatesAutoresizingMaskIntoConstraints = false
            tile.addSubview(imageView)
            NSLayoutConstraint.activate([
                imageView.leadingAnchor.constraint(equalTo: tile.leadingAnchor),
                imageView.trailingAnchor.constraint(equalTo: tile.trailingAnchor),
                imageView.topAnchor.constraint(equalTo: tile.topAnchor),
                imageView.bottomAnchor.constraint(equalTo: tile.bottomAnchor),
            ])
        } else {
            let icon = NSImageView(image: NSImage(systemSymbolName: symbol(for: item.kind), accessibilityDescription: nil) ?? NSImage())
            icon.contentTintColor = QuickShotTheme.icon
            icon.translatesAutoresizingMaskIntoConstraints = false
            tile.addSubview(icon)
            NSLayoutConstraint.activate([
                icon.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
                icon.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 18),
                icon.heightAnchor.constraint(equalToConstant: 18),
            ])
        }

        titleLabel.stringValue = item.title
        titleLabel.font = QuickShotTheme.Font.body
        titleLabel.textColor = QuickShotTheme.primaryText
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        metaLabel.stringValue = "\(item.kind.rawValue.capitalized) · \(item.source) · \(Self.relativeDate(item.date))"
        metaLabel.font = QuickShotTheme.Font.meta
        metaLabel.textColor = QuickShotTheme.secondaryText
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(metaLabel)

        pinView.image = NSImage(systemSymbolName: item.pinned ? "pin.fill" : "pin", accessibilityDescription: nil)
        pinView.contentTintColor = item.pinned ? QuickShotTheme.accent : QuickShotTheme.icon
        pinView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pinView)

        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 52).isActive = true
        NSLayoutConstraint.activate([
            tile.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            tile.centerYAnchor.constraint(equalTo: centerYAnchor),
            tile.widthAnchor.constraint(equalToConstant: 36),
            tile.heightAnchor.constraint(equalToConstant: 36),

            pinView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            pinView.centerYAnchor.constraint(equalTo: centerYAnchor),
            pinView.widthAnchor.constraint(equalToConstant: 14),
            pinView.heightAnchor.constraint(equalToConstant: 14),

            titleLabel.leadingAnchor.constraint(equalTo: tile.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: pinView.leadingAnchor, constant: -8),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 9),

            metaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
        ])
        updateChrome()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { handler() }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { accessibilitySummary }
    override func accessibilityValue() -> Any? { selected ? L("selected") : nil }
    override func accessibilityPerformPress() -> Bool { handler(); return true }

    private func updateChrome() {
        layer?.backgroundColor = (selected ? QuickShotTheme.selected : hovering ? QuickShotTheme.hover : NSColor.clear).cgColor
        layer?.borderWidth = selected ? 1 : 0
        layer?.borderColor = QuickShotTheme.accent.cgColor
    }

    private func symbol(for kind: QSKind) -> String {
        switch kind {
        case .script, .json: return "curlybraces"
        case .url: return "link"
        case .text: return "doc.text"
        case .file: return "folder"
        case .image: return "photo"
        }
    }

    private func thumbnail(for item: QSClipboardItem) -> NSImage? {
        guard let data = item.imageData,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 72,
                  kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: thumbnail, size: NSSize(width: 36, height: 36))
    }

    private static func relativeDate(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
