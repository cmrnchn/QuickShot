import Cocoa

@MainActor
final class QSCopyPromptController: NSObject {
    private var panel: NSPanel?
    private var timer: Timer?
    private var state: QSPromptState?
    weak var coordinator: QSCoordinator?
    func show(_ item: QSClipboardItem) {
        close(); state = QSPromptState(item: item, now: Date.timeIntervalSinceReferenceDate)
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 430, height: 135), styleMask: [.nonactivatingPanel, .titled, .closable], backing: .buffered, defer: false)
        p.title = "\(item.kind.rawValue.capitalized) copied"; p.hidesOnDeactivate = false; p.level = .floating; p.isReleasedWhenClosed = false
        let open = QSButton("Open actions") { [weak self] in guard let self, let item = self.state?.item else { return }; self.coordinator?.select(item); self.coordinator?.showShelf(); self.close() }
        let save = QSButton("Save…") { [weak self] in guard let self, let item = self.state?.item else { return }; self.coordinator?.save(item); self.close() }
        let buttons = QSUI.stack([open, save], vertical: false)
        if item.kind == .script || item.kind == .image { buttons.addArrangedSubview(QSButton("Open editor") { [weak self] in guard let self, let item = self.state?.item else { return }; if self.coordinator?.select(item) == true { self.coordinator?.openSelectedEditor() }; self.close() }) }
        if let definition = coordinator?.workflows.first(where: { $0.inPrompt && ($0.input == item.kind || $0.input == .text && item.text != nil) }) {
            buttons.addArrangedSubview(QSButton("Workflow") { [weak self] in
                guard let self, let item = self.state?.item else { return }
                self.close(); self.coordinator?.runWorkflow(definition, item: item)
            })
        }
        QSUI.pin(QSUI.stack([QSUI.label(item.title, bold: true), buttons]), to: p.contentView!, inset: 14)
        let screen = NSScreen.preferredVisibleFrame; p.setFrameOrigin(NSPoint(x: screen.maxX - 450, y: screen.maxY - 160)); p.orderFrontRegardless(); panel = p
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
