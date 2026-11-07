import Cocoa

@MainActor
final class QSWindowController: NSWindowController, NSWindowDelegate {
    var discardDecision: (String) -> Bool = QSUI.canDiscard
    private let coordinator: QSCoordinator
    private let workspace = NSView()
    private let status = QSUI.label("Stored on this Mac · ⌘⇧V")
    private var displayedID: UUID?
    private var activeTextView: ScopedUndoTextView?
    private var activeOriginal = ""
    private var workflowView: QSWorkflowBuilderController?
    private var retainedPreviewWindows: [NSWindow] = []
    init(coordinator: QSCoordinator) {
        self.coordinator = coordinator
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "QuickShot · Capture. Collect. Act."; window.minSize = NSSize(width: 820, height: 620); window.isReleasedWhenClosed = false
        super.init(window: window); window.delegate = self; window.center()
        window.contentView = QSBackgroundView(frame: window.contentView!.bounds)
        let navigation = QSUI.stack([
            QSButton("Clipboard & actions", symbol: "doc.on.clipboard") { [weak self] in guard let self, self.canLeaveWorkspace() else { return }; self.workflowView = nil; self.displayedID = nil; self.renderSelection() },
            NSView(),
            QSButton("Clipboard shelf", symbol: "square.stack") { [weak coordinator] in coordinator?.showShelf() },
            QSButton("Capture", symbol: "viewfinder") { [weak self] in self?.window?.orderOut(nil); (NSApp.delegate as? AppDelegate)?.perform(NSSelectorFromString("captureScreen")) },
            QSButton("Custom workflows", symbol: "arrow.triangle.branch") { [weak self] in self?.showWorkflows() },
            QSButton("Clipboard settings", symbol: "gearshape") { [weak coordinator] in coordinator?.showSettings() }
        ], vertical: false)
        navigation.arrangedSubviews.compactMap { $0 as? NSButton }.forEach {
            $0.setContentHuggingPriority(.required, for: .horizontal)
            $0.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        let body = QSUI.stack([QSUI.wrapped(navigation), QSUI.wrapped(workspace), QSUI.wrapped(status, inset: 10)], spacing: 0)
        for child in body.arrangedSubviews { child.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true }
        workspace.heightAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
        QSUI.pin(body, to: window.contentView!)
        coordinator.onStatus = { [weak self] message in self?.status.stringValue = message }
        renderSelection()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func windowWillClose(_ notification: Notification) { (NSApp.delegate as? AppDelegate)?.returnFocusIfNeeded() }
    private func mount(_ view: NSView) {
        (workspace.subviews.first as? QSScriptWorkspaceController)?.discardUndoHistory()
        activeTextView?.discardUndoHistory(); activeTextView = nil
        workspace.subviews.forEach { $0.removeFromSuperview() }; QSUI.pin(view, to: workspace)
    }
    func canLeaveWorkspace() -> Bool {
        if let script = workspace.subviews.first as? QSScriptWorkspaceController { return script.canLeave(discard: discardDecision) }
        if let workflowView { return workflowView.canLeave(discard: discardDecision) }
        if let text = activeTextView, text.string != activeOriginal { return discardDecision("Discard unsaved text edits?") }
        return true
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { canLeaveWorkspace() }
    func showWorkflows() { guard canLeaveWorkspace() else { return }; let view = QSWorkflowBuilderController(coordinator: coordinator); workflowView = view; mount(view) }
    @discardableResult func showScript(_ item: QSClipboardItem) -> Bool {
        guard canLeaveWorkspace() else { return false }
        workflowView = nil; displayedID = item.id; mount(QSScriptWorkspaceController(item: item, coordinator: coordinator)); return true
    }
    func renderSelection() {
        guard workflowView == nil else { return }
        guard let item = coordinator.selected ?? coordinator.items.first else { mount(QSUI.stack([QSUI.label("Your clipboard, with more possibilities", size: 22, bold: true), QSUI.label("Copy text, a script, a link or an image to get started. Captures and copied content stay on this Mac."), QSButton("Capture screenshot") { [weak self] in self?.window?.orderOut(nil); (NSApp.delegate as? AppDelegate)?.perform(NSSelectorFromString("captureScreen")) }])); return }
        guard displayedID != item.id else { return }; displayedID = item.id; coordinator.selected = item
        if item.kind == .script { mount(QSScriptWorkspaceController(item: item, coordinator: coordinator)); return }
        let heading = QSUI.label(item.title, size: 20, bold: true)
        let metadata = QSUI.label("\(item.kind.rawValue.capitalized) · \(item.source)", size: 12)
        let actions = QSUI.stack([], vertical: false)
        actions.addArrangedSubview(QSButton("Copy") { [weak coordinator] in coordinator?.copy(item) })
        actions.addArrangedSubview(QSButton("Save…") { [weak self, weak coordinator] in
            if let text = self?.activeTextView?.string {
                do { coordinator?.save(try QSClipboardItem(text: text, source: "QuickShot edit")) { [weak self] success in if success { self?.activeOriginal = text } } } catch { QSUI.error(error) }
            } else { coordinator?.save(item) }
        })
        let preview: NSView
        var textSession: ScopedUndoTextView?
        if let data = item.imageData, let image = NSImage(data: data) {
            let imageView = QSPreviewImageView(); imageView.image = image; imageView.imageScaling = .scaleProportionallyUpOrDown; preview = imageView
            actions.addArrangedSubview(QSButton("Open editor") { [weak coordinator] in coordinator?.openImage(item) })
            for step in [QSWorkflowStep.ocr, .redact, .resize] { actions.addArrangedSubview(QSButton(step == .ocr ? "Extract text" : step == .redact ? "Redact" : "Resize") { [weak coordinator] in coordinator?.imageAction(step, item: item) }) }
        } else {
            let text = ScopedUndoTextView(); textSession = text; text.isRichText = false; text.allowsUndo = true; text.font = .monospacedSystemFont(ofSize: 13, weight: .regular); text.string = item.text ?? item.files.map(\.path).joined(separator: "\n"); text.textContainerInset = NSSize(width: 14, height: 16); text.textColor = .labelColor; text.backgroundColor = .textBackgroundColor
            let scroll = NSScrollView(); scroll.documentView = text; scroll.hasVerticalScroller = true; text.isVerticallyResizable = true; text.textContainer?.widthTracksTextView = true; preview = scroll
            actions.addArrangedSubview(QSButton("Copy edited") { [weak self, weak coordinator, weak text] in guard let value = text?.string else { return }; do { let edited = try QSClipboardItem(text: value, source: "QuickShot edit"); coordinator?.record(edited); coordinator?.copy(edited, plain: true); self?.activeOriginal = value } catch { QSUI.error(error) } })
            actions.addArrangedSubview(QSButton("Plain text") { [weak coordinator] in coordinator?.copy(item, plain: true) })
            if item.kind == .url || item.kind == .file { actions.addArrangedSubview(QSButton("Open / Reveal") { [weak coordinator] in do { try coordinator?.openReference(item) } catch { QSUI.error(error) } }) }
            let transform = NSPopUpButton(); transform.addItem(withTitle: "Transform…"); transform.addItems(withTitles: QSTextTransform.allCases.map(\.title))
            let apply = QSButton("Apply") { [weak coordinator, weak transform, weak text] in
                guard let index = transform?.indexOfSelectedItem, index > 0, let value = text?.string else { return }
                do { coordinator?.transform(QSTextTransform.allCases[index - 1], item: try QSClipboardItem(text: value, source: "QuickShot edit")) } catch { QSUI.error(error) }
            }
            actions.addArrangedSubview(transform); actions.addArrangedSubview(apply)
            actions.addArrangedSubview(QSButton("Treat as script") { [weak self, weak text] in
                guard let self, let value = text?.string else { return }
                do {
                    var edited = try QSClipboardItem(text: value, source: "QuickShot edit"); edited.kind = .script
                    self.mount(QSScriptWorkspaceController(item: edited, coordinator: self.coordinator))
                } catch { QSUI.error(error) }
            })
        }
        preview.heightAnchor.constraint(greaterThanOrEqualToConstant: 230).isActive = true
        let buttons = actions.arrangedSubviews
        buttons.forEach { actions.removeArrangedSubview($0); $0.removeFromSuperview() }
        (buttons.first(where: { ($0 as? QSButton)?.title == "Copy edited" }) as? QSButton)?.isPrimary = true
        let primary = QSUI.stack(Array(buttons.prefix(item.imageData == nil ? 3 : 2)), vertical: false, spacing: 6)
        let secondary = QSUI.stack([QSUI.label(item.imageData == nil ? "Transform & actions" : "Image actions", size: 16, bold: true)] + Array(buttons.dropFirst(item.imageData == nil ? 3 : 2)) + [NSView()], spacing: 10)
        let inspector = QSUI.wrapped(secondary, inset: 18)
        inspector.widthAnchor.constraint(equalToConstant: 250).isActive = true
        QSUI.surface(inspector, color: QSTheme.linen)
        let document = QSUI.stack([heading, metadata, preview, QSUI.label("Stored locally · Original preserved", size: 11)], spacing: 12)
        preview.widthAnchor.constraint(equalTo: document.widthAnchor).isActive = true
        let paper = QSUI.wrapped(document, inset: 20)
        QSUI.surface(paper, color: NSColor.textBackgroundColor)
        let content = QSUI.stack([paper, inspector], vertical: false, spacing: 0)
        [paper, inspector].forEach { $0.heightAnchor.constraint(equalTo: content.heightAnchor).isActive = true }
        let commandRow = QSUI.stack([QSUI.label(item.imageData == nil ? "Text editor" : "Image", size: 16, bold: true), NSView(), primary], vertical: false)
        let layout = QSUI.stack([commandRow, content], spacing: 12)
        [commandRow, content].forEach { $0.widthAnchor.constraint(equalTo: layout.widthAnchor).isActive = true }
        mount(layout)
        activeTextView = textSession; activeOriginal = textSession?.string ?? ""
    }
}
