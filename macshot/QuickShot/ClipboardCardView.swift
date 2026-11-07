import Cocoa

/// An item remains one keyboard-accessible button; presentation separates its
/// title/preview from provenance rather than exposing an undifferentiated blob.
@MainActor
final class QSClipboardCardView: NSButton {
    private let item: QSClipboardItem
    init(item: QSClipboardItem, selected: Bool, action: @escaping () -> Void) {
        self.item = item
        super.init(frame: .zero)
        title = ""; isBordered = false; setButtonType(.toggle)
        state = selected ? .on : .off
        target = self; self.action = #selector(invoke)
        handler = action
        setAccessibilityLabel("\(item.kind.rawValue.capitalized): \(item.title). \(item.source)\(item.pinned ? ". Pinned" : "")")
        toolTip = item.title
        widthAnchor.constraint(equalToConstant: QSTheme.cardWidth).isActive = true
        heightAnchor.constraint(equalToConstant: QSTheme.cardHeight).isActive = true
    }
    private var handler: (() -> Void)?
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func invoke() { handler?() }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        (state == .on ? NSColor.controlAccentColor.withAlphaComponent(0.12) : NSColor.textBackgroundColor.withAlphaComponent(0.34)).setFill(); path.fill()
        (state == .on ? NSColor.controlAccentColor.withAlphaComponent(0.6) : NSColor.separatorColor.withAlphaComponent(0.5)).setStroke(); path.lineWidth = 0.5; path.stroke()
        let width = bounds.width - 24
        if let image {
            let source = image.size
            let scale = min(width / max(1, source.width), 64 / max(1, source.height))
            let size = NSSize(width: source.width * scale, height: source.height * scale)
            image.draw(in: NSRect(x: (bounds.width-size.width)/2, y: 44, width: size.width, height: size.height))
        } else {
            drawText(item.title, in: NSRect(x: 12, y: 65, width: width, height: 45), font: .systemFont(ofSize: 14, weight: .medium), color: .labelColor)
            if let value = item.text, value != item.title {
                drawText(String(value.prefix(120)).replacingOccurrences(of: "\n", with: " "), in: NSRect(x: 12, y: 37, width: width, height: 28), font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
            }
        }
        let meta = "\(item.pinned ? "Pinned · " : "")\(item.kind.rawValue.capitalized) · \(item.source)"
        drawText(meta, in: NSRect(x: 12, y: 10, width: width, height: 25), font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
    }
    private func drawText(_ text: String, in rect: NSRect, font: NSFont, color: NSColor) {
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
