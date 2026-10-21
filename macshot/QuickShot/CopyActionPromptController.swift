import Cocoa

@MainActor
final class QSCopyPromptController: NSObject {
    private var panel: NSPanel?
    private var timer: Timer?
    private var state: QSPromptState?
    weak var coordinator: QSCoordinator?
    func show(_ item: QSClipboardItem) {
        close(); state = QSPromptState(item: item, now: Date.timeIntervalSinceReferenceDate)
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 390, height: 112), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false; p.level = .floating; p.isReleasedWhenClosed = false
        let container = NSView(frame: p.contentView?.bounds ?? .zero)
        container.wantsLayer = true
        container.layer?.backgroundColor = QuickShotTheme.composer.cgColor
        container.layer?.cornerRadius = QuickShotTheme.Radius.hud
        container.layer?.borderWidth = 1
        container.layer?.borderColor = QuickShotTheme.controlLine.cgColor
        p.contentView = container
        let open = QSButton("Open actions") { [weak self] in guard let self, let item = self.state?.item else { return }; self.coordinator?.select(item); self.coordinator?.showShelf(); self.close() }
        let save = QSButton("Save…") { [weak self] in guard let self, let item = self.state?.item else { return }; self.coordinator?.save(item); self.close() }
        let buttons = QSUI.stack([open, save], vertical: false)
        if item.kind == .script { buttons.addArrangedSubview(QSButton("Review & Run") { [weak self] in guard let self, let item = self.state?.item else { return }; self.coordinator?.select(item); self.coordinator?.showShelf(); self.close() }) }
        if let definition = coordinator?.workflows.first(where: { $0.inPrompt && ($0.input == item.kind || $0.input == .text && item.text != nil) }) {
            buttons.addArrangedSubview(QSButton("Workflow") { [weak self] in
                guard let self, let item = self.state?.item else { return }
                self.close(); self.coordinator?.runWorkflow(definition, item: item)
            })
        }
        let copied = QSUI.label("\(item.kind.rawValue.capitalized) copied", size: 12, bold: true)
        let title = QSUI.label(item.title, size: 12)
        title.lineBreakMode = .byTruncatingTail
        QSUI.pin(QSUI.stack([copied, title, buttons], spacing: 8), to: p.contentView!, inset: 14)
        let screen = NSScreen.preferredVisibleFrame
        p.setFrameOrigin(NSPoint(x: screen.maxX - p.frame.width - 12, y: screen.maxY - p.frame.height - 12))
        p.orderFrontRegardless(); panel = p
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let p = self.panel else { return }
                let now = Date.timeIntervalSinceReferenceDate
                self.state?.setHovering(p.frame.contains(NSEvent.mouseLocation) || p.isKeyWindow, now: now)
                if self.state?.expired(now: now) == true { self.close() }
            }
        }
    }
    func close() { timer?.invalidate(); timer = nil; panel?.close(); panel = nil; state = nil }
}
