import Cocoa

@MainActor
final class QSButton: NSButton {
    var handler: (() -> Void)?
    init(_ title: String, symbol: String? = nil, handler: @escaping () -> Void) {
        super.init(frame: .zero); self.title = title; self.handler = handler
        QuickShotTheme.styleSecondaryButton(self)
        target = self; action = #selector(invoke)
        if let symbol {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
            imagePosition = .imageLeading
            contentTintColor = QuickShotTheme.icon
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func invoke() { handler?() }
}
@MainActor
enum QSUI {
    static func label(_ text: String, size: CGFloat = 13, bold: Bool = false) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: text)
        l.font = .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        l.textColor = bold ? QuickShotTheme.primaryText : QuickShotTheme.secondaryText
        return l
    }
    static func stack(_ views: [NSView], vertical: Bool = true, spacing: CGFloat = 10) -> NSStackView {
        let s = NSStackView(views: views); s.orientation = vertical ? .vertical : .horizontal; s.alignment = vertical ? .leading : .centerY; s.distribution = .fill; s.spacing = spacing; return s
    }
    static func pin(_ view: NSView, to container: NSView, inset: CGFloat = 0) {
        view.translatesAutoresizingMaskIntoConstraints = false; container.addSubview(view)
        NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: inset), view.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -inset), view.topAnchor.constraint(equalTo: container.topAnchor, constant: inset), view.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -inset)])
    }
    static func wrapped(_ view: NSView, inset: CGFloat = 16) -> NSView { let c = NSView(); pin(view, to: c, inset: inset); return c }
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
final class QSBackgroundView: NSView {
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) { QuickShotTheme.main.setFill(); dirtyRect.fill() }
}

@MainActor
final class QSPreviewImageView: NSImageView {
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
}
