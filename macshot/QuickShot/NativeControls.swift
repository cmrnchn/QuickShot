import Cocoa

@MainActor
final class QSButton: NSButton {
    var handler: (() -> Void)?
    var isPrimary = false { didSet { needsDisplay = true } }
    init(_ title: String, symbol: String? = nil, handler: @escaping () -> Void) {
        super.init(frame: .zero); self.title = title; self.handler = handler; bezelStyle = .rounded
        isBordered = false; font = .systemFont(ofSize: 13); contentTintColor = .labelColor
        target = self; action = #selector(invoke)
        setContentCompressionResistancePriority(.required, for: .vertical)
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: title); imagePosition = .imageLeading }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var intrinsicContentSize: NSSize {
        let textWidth = (title as NSString).size(withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 13)]).width
        return NSSize(width: ceil(textWidth) + 24 + (image == nil ? 0 : 22), height: 32)
    }
    override func draw(_ dirtyRect: NSRect) {
        let background = isPrimary ? QSTheme.ink : NSColor.textBackgroundColor.withAlphaComponent(0.75)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        background.withAlphaComponent(isHighlighted ? 0.65 : (isEnabled ? 1 : 0.4)).setFill(); path.fill()
        NSColor.separatorColor.withAlphaComponent(0.4).setStroke(); path.lineWidth = 0.5; path.stroke()
        let color = isPrimary ? NSColor.white : (isEnabled ? .labelColor : .disabledControlTextColor)
        let textFont = font ?? NSFont.systemFont(ofSize: 13)
        let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center; paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.font: textFont, .foregroundColor: color, .paragraphStyle: paragraph]
        let textSize = (title as NSString).size(withAttributes: attributes)
        let iconWidth: CGFloat = image == nil ? 0 : 22
        let combinedWidth = min(bounds.width - 16, textSize.width + iconWidth)
        let start = bounds.midX - combinedWidth / 2
        if let image {
            let tinted = image.withSymbolConfiguration(.init(paletteColors: [color])) ?? image
            tinted.draw(in: NSRect(x: start, y: bounds.midY - 8, width: 16, height: 16), from: .zero, operation: .sourceOver, fraction: isEnabled ? 1 : 0.4, respectFlipped: true, hints: nil)
        }
        (title as NSString).draw(in: NSRect(x: start + iconWidth, y: bounds.midY - textSize.height / 2, width: combinedWidth - iconWidth, height: textSize.height), withAttributes: attributes)
    }
    @objc private func invoke() { handler?() }
}
@MainActor
enum QSUI {
    static func label(_ text: String, size: CGFloat = 13, bold: Bool = false) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: text); l.font = .systemFont(ofSize: size, weight: bold ? .semibold : .regular); return l
    }
    static func stack(_ views: [NSView], vertical: Bool = true, spacing: CGFloat = 10) -> NSStackView {
        let s = NSStackView(views: views); s.orientation = vertical ? .vertical : .horizontal; s.alignment = vertical ? .leading : .centerY; s.distribution = .fill; s.spacing = spacing; return s
    }
    static func pin(_ view: NSView, to container: NSView, inset: CGFloat = 0) {
        view.translatesAutoresizingMaskIntoConstraints = false; container.addSubview(view)
        NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: inset), view.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -inset), view.topAnchor.constraint(equalTo: container.topAnchor, constant: inset), view.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -inset)])
    }
    static func wrapped(_ view: NSView, inset: CGFloat = 16) -> NSView { let c = NSView(); pin(view, to: c, inset: inset); return c }
    static func surface(_ view: NSView, color: NSColor, radius: CGFloat = 0) {
        view.layer?.backgroundColor = nil
        let backing = QSColorSurfaceView(color: color, radius: radius)
        backing.frame = view.bounds; backing.autoresizingMask = [.width, .height]
        view.addSubview(backing, positioned: .below, relativeTo: nil)
    }
    static func scrollable(_ content: NSView, inset: CGFloat = 16) -> NSScrollView {
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        let document = QSFlippedDocument(); document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document; pin(content, to: document, inset: inset)
        document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        return scroll
    }
    static func field(_ label: String, _ field: NSView) -> NSView { let s = stack([self.label(label, size: 12), field], spacing: 5); field.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true; return s }
    static func error(_ error: Error) { let a = NSAlert(); a.messageText = "QuickShot"; a.informativeText = error.localizedDescription; a.runModal() }
    static func canDiscard(_ title: String) -> Bool {
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = "Copy or save edited content to retain it."
        alert.addButton(withTitle: "Keep editing"); alert.addButton(withTitle: "Discard edits")
        return alert.runModal() == .alertSecondButtonReturn
    }
    static func confirm(_ title: String, _ detail: String, action: String) -> Bool { let a = NSAlert(); a.messageText = title; a.informativeText = detail; a.addButton(withTitle: action); a.addButton(withTitle: "Cancel"); return a.runModal() == .alertFirstButtonReturn }
}

@MainActor
private final class QSFlippedDocument: NSView { override var isFlipped: Bool { true } }

@MainActor
private final class QSColorSurfaceView: NSView {
    let color: NSColor
    let radius: CGFloat
    init(color: NSColor, radius: CGFloat) { self.color = color; self.radius = radius; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        color.setFill(); NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }
}

@MainActor
final class QSBackgroundView: NSView {
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) { QSTheme.linen.setFill(); dirtyRect.fill() }
}

@MainActor
final class QSPreviewImageView: NSImageView {
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
}
