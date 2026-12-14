import Cocoa

/// An item remains one keyboard-accessible button. The kind chip is the copied type
/// (Picture, Text, Script, and the rest). Command-click, Shift-click, and drags are
/// tracked here so the button does not turn them into a plain click.
@MainActor
final class QSClipboardCardView: NSButton {
    /// A small movement stays a click. A deliberate pull starts a drag.
    private static let dragThreshold: CGFloat = 8
    private var item: QSClipboardItem
    private let large: Bool
    private var inGroup: Bool
    private var groupCaption: String?
    private var mark: QSCaptureMark?
    private var onPrimary: ((NSEvent) -> Void)?
    private var onDrag: ((NSEvent) -> Void)?
    init(item: QSClipboardItem, selected: Bool, large: Bool, inGroup: Bool, primary: @escaping (NSEvent) -> Void, drag: @escaping (NSEvent) -> Void) {
        self.item = item
        self.large = large
        self.inGroup = inGroup
        self.groupCaption = nil
        self.mark = nil
        super.init(frame: .zero)
        title = ""; isBordered = false; setButtonType(.toggle)
        state = selected ? .on : .off
        target = self; self.action = #selector(invoke)
        onPrimary = primary
        onDrag = drag
        apply(item: item, selected: selected, inGroup: inGroup)
    }
    func apply(item: QSClipboardItem, selected: Bool, inGroup: Bool, groupCaption: String? = nil, mark: QSCaptureMark? = nil) {
        self.item = item
        self.inGroup = inGroup
        self.groupCaption = groupCaption
        self.mark = mark
        state = selected ? .on : .off
        let typeName = mark?.title ?? item.kind.shelfTitle
        let groupNote = groupCaption.map { ". \($0)" } ?? ""
        setAccessibilityLabel("\(typeName): \(item.title). \(item.source)\(groupNote)\(item.pinned ? ". Pinned" : "")")
        toolTip = "\(typeName) · \(item.title)" + (groupCaption.map { " · \($0)" } ?? "")
        needsDisplay = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func invoke() {
        let event = NSApp.currentEvent ?? NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        if let event { onPrimary?(event) }
    }
    override func mouseDown(with event: NSEvent) {
        let origin = convert(event.locationInWindow, from: nil)
        var dragged = false
        window?.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: NSEvent.foreverDuration, mode: .eventTracking) { [weak self] next, stop in
            guard let self, let next else { stop.pointee = true; return }
            if next.type == .leftMouseDragged {
                let point = self.convert(next.locationInWindow, from: nil)
                if !dragged, hypot(point.x - origin.x, point.y - origin.y) >= Self.dragThreshold {
                    dragged = true
                    self.onDrag?(next)
                    stop.pointee = true
                }
            } else {
                if !dragged { self.onPrimary?(next) }
                stop.pointee = true
            }
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        let radius: CGFloat = large ? 14 : 8
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        (state == .on ? QSTheme.selectionFill : QSTheme.cardFill).setFill(); path.fill()
        let stroke = state == .on ? QSTheme.selectionStroke : (mark?.color.withAlphaComponent(0.85) ?? QSTheme.hairline)
        stroke.setStroke(); path.lineWidth = state == .on || mark != nil ? 1.5 : 0.5; path.stroke()
        let chip = drawChip(mark?.title ?? (item.captureID != nil || item.groupID != nil ? "Image" : item.kind.shelfTitle))
        if inGroup { drawGroupMark() }
        let width = bounds.width - 28
        let previewTop = chip.minY - 8
        if let image {
            let source = image.size
            let maxHeight = large ? 156.0 : 52.0
            let scale = min(width / max(1, source.width), maxHeight / max(1, source.height))
            let size = NSSize(width: source.width * scale, height: source.height * scale)
            image.draw(in: NSRect(x: (bounds.width - size.width) / 2, y: max(36, previewTop - size.height - 4), width: size.width, height: size.height))
        } else {
            drawText(item.title, in: NSRect(x: 14, y: large ? 78 : 52, width: width, height: large ? 62 : 40), font: .systemFont(ofSize: large ? 15 : 13, weight: .medium), color: .labelColor)
            if let value = item.text, value != item.title {
                drawText(String(value.prefix(160)).replacingOccurrences(of: "\n", with: " "), in: NSRect(x: 14, y: 40, width: width, height: large ? 34 : 22), font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
            }
        }
        let meta = "\(item.pinned ? "Pinned · " : "")\(item.source)"
        var metaWidth = width
        if let groupCaption {
            let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            let captionSize = (groupCaption as NSString).size(withAttributes: [.font: font])
            let captionRect = NSRect(x: bounds.width - captionSize.width - 14, y: 10, width: captionSize.width + 2, height: 16)
            drawText(groupCaption, in: captionRect, font: font, color: .secondaryLabelColor)
            metaWidth = max(40, captionRect.minX - 18)
        }
        drawText(meta, in: NSRect(x: 14, y: 10, width: metaWidth, height: 22), font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
    }
    @discardableResult private func drawChip(_ title: String) -> NSRect {
        let font = NSFont.systemFont(ofSize: large ? 11 : 10, weight: .bold)
        let textSize = (title as NSString).size(withAttributes: [.font: font])
        let rect = NSRect(x: 12, y: bounds.height - textSize.height - 16, width: textSize.width + 16, height: textSize.height + 6)
        let pill = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        typeColor.withAlphaComponent(0.18).setFill(); pill.fill()
        let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center
        (title as NSString).draw(in: rect.insetBy(dx: 0, dy: 3), withAttributes: [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph])
        return rect
    }
    private var typeColor: NSColor {
        if let mark { return mark.color }
        if item.captureID != nil || item.groupID != nil { return .systemBlue }
        switch item.kind {
        case .text: return .systemGray
        case .script: return .systemOrange
        case .json: return .systemPurple
        case .url: return .systemTeal
        case .image: return .systemGreen
        case .file: return .systemBrown
        }
    }
    private func drawGroupMark() {
        let mark = NSRect(x: bounds.maxX - 28, y: bounds.maxY - 28, width: 16, height: 16)
        QSTheme.chipFill.setFill()
        NSBezierPath(ovalIn: mark).fill()
        QSTheme.chipText.setFill()
        NSBezierPath(ovalIn: mark.insetBy(dx: 5, dy: 5)).fill()
    }
    private func drawText(_ text: String, in rect: NSRect, font: NSFont, color: NSColor) {
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
