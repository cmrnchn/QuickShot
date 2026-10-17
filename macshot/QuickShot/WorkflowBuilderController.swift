import Cocoa

@MainActor
final class QSWorkflowBuilderController: NSView {
    private let coordinator: QSCoordinator
    private var draft = QSWorkflow.presets[0]
    private var savedState = QSWorkflowDraftState(saved: QSWorkflow.presets[0])
    private let name = NSTextField()
    private let input = NSPopUpButton()
    private let prompt = NSButton(checkboxWithTitle: "Show in copy prompt", target: nil, action: nil)
    private let dimension = NSTextField(string: "1200")
    private let steps = NSStackView()
    private let picker = NSPopUpButton()
    private let sourceLabel = QSUI.label("Select a clipboard item to preview")
    private var previewWindow: NSWindow?
    init(coordinator: QSCoordinator) {
        self.coordinator = coordinator; super.init(frame: .zero)
        input.addItems(withTitles: QSKind.allCases.map(\.rawValue)); name.stringValue = draft.name
        picker.addItems(withTitles: QSWorkflowStep.allCases.map(\.title))
        let presets = NSPopUpButton(); presets.addItems(withTitles: coordinator.workflows.map(\.name))
        coordinator.onWorkflowsChanged = { [weak self, weak presets] in
            guard let self, let presets else { return }
            presets.removeAllItems(); presets.addItems(withTitles: self.coordinator.workflows.map(\.name))
            if let index = self.coordinator.workflows.firstIndex(where: { $0.id == self.draft.id }) { presets.selectItem(at: index) }
        }
        let choose = QSButton("Load") { [weak self, weak presets] in guard let self, let index = presets?.indexOfSelectedItem, self.coordinator.workflows.indices.contains(index), self.canLeave() else { return }; self.draft = self.coordinator.workflows[index]; self.savedState.didSave(self.draft); self.restoreFields(); self.renderSteps() }
        let fresh = QSButton("New") { [weak self] in guard let self, self.canLeave() else { return }; self.draft = QSWorkflow(name: "New workflow", input: self.coordinator.selected?.kind ?? .text, steps: [.copy]); self.restoreFields(); self.renderSteps() }
        let header = QSUI.stack([QSUI.label("Custom workflows", size: 20, bold: true), presets, choose, fresh], vertical: false)
        let fields = QSUI.stack([QSUI.field("Name", name), QSUI.field("Accepts", input), prompt], vertical: false)
        steps.orientation = .vertical; steps.alignment = .leading; steps.spacing = 6
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.documentView = steps
        steps.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([steps.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor), steps.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor), steps.topAnchor.constraint(equalTo: scroll.contentView.topAnchor)])
        scroll.heightAnchor.constraint(equalToConstant: 175).isActive = true
        let add = QSButton("Add step") { [weak self, weak picker] in guard let self, let index = picker?.indexOfSelectedItem, QSWorkflowStep.allCases.indices.contains(index) else { return }; self.syncFields(); self.draft.steps.append(QSWorkflowStep.allCases[index]); self.renderSteps() }
        let folder = QSButton("Choose save folder…") { [weak self] in self?.chooseFolder() }
        let controls = QSUI.stack([picker, add], vertical: false)
        let options = QSUI.stack([QSUI.label("Resize max px:", size: 12), dimension, QSButton("Redaction categories…") { [weak self] in self?.chooseRedactionCategories() }, folder], vertical: false)
        dimension.widthAnchor.constraint(equalToConstant: 65).isActive = true
        let actions = QSUI.stack([
            QSButton("Save workflow") { [weak self] in guard let self else { return }; self.syncFields(); let snapshot = self.draft; self.coordinator.saveWorkflow(snapshot) { [weak self] success in if success { self?.savedState.didSave(snapshot) } } },
            QSButton("Delete workflow") { [weak self] in guard let self else { return }; self.coordinator.removeWorkflow(self.draft) },
            QSButton("Preview result") { [weak self] in self?.preview() },
            QSButton("Run workflow") { [weak self] in guard let self, let item = self.coordinator.selected else { return }; self.syncFields(); self.coordinator.runWorkflow(self.draft, item: item) },
            QSButton("Cancel run") { [weak coordinator] in coordinator?.cancelWorkflow() }
        ], vertical: false)
        let stack = QSUI.stack([header, fields, scroll, controls, options, sourceLabel, actions]); scroll.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        QSUI.pin(stack, to: self); restoreFields(); renderSteps()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func canLeave(discard: (String) -> Bool = QSUI.canDiscard) -> Bool {
        syncFields()
        return !savedState.isDirty(draft) || discard("Discard unsaved workflow changes?")
    }
    private func syncFields() { draft.name = name.stringValue; draft.input = QSKind(rawValue: input.titleOfSelectedItem ?? "text") ?? .text; draft.inPrompt = prompt.state == .on; draft.maximumDimension = min(8192, max(1, dimension.integerValue)) }
    private func restoreFields() { name.stringValue = draft.name; input.selectItem(withTitle: draft.input.rawValue); prompt.state = draft.inPrompt ? .on : .off; dimension.integerValue = draft.maximumDimension }
    private func renderSteps() {
        steps.arrangedSubviews.forEach { steps.removeArrangedSubview($0); $0.removeFromSuperview() }
        for (i, step) in draft.steps.enumerated() {
            let row = QSUI.stack([QSUI.label("\(i + 1). \(step.title)\(step.isEffect ? " · Effect on Run only" : "")"),
                QSButton("↑") { [weak self] in guard let self, i > 0 else { return }; self.syncFields(); self.draft.steps.swapAt(i, i - 1); self.renderSteps() },
                QSButton("↓") { [weak self] in guard let self, i + 1 < self.draft.steps.count else { return }; self.syncFields(); self.draft.steps.swapAt(i, i + 1); self.renderSteps() },
                QSButton("Remove") { [weak self] in guard let self else { return }; self.syncFields(); self.draft.steps.remove(at: i); self.renderSteps() }
            ], vertical: false)
            steps.addArrangedSubview(row)
        }
        sourceLabel.stringValue = "Selected: \(coordinator.selected?.title ?? "none") · Originals preserved"
    }
    private func chooseRedactionCategories() {
        let alert = NSAlert(); alert.messageText = "Workflow redaction categories"
        let buttons = QSRedactionCategory.allCases.map { category -> NSButton in
            let button = NSButton(checkboxWithTitle: category.title, target: nil, action: nil)
            button.state = draft.redactionCategories.contains(category) ? .on : .off; return button
        }
        let choices = QSUI.stack(buttons); choices.frame = NSRect(x: 0, y: 0, width: 330, height: 160); alert.accessoryView = choices
        alert.addButton(withTitle: "Use categories"); alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { draft.redactionCategories = zip(QSRedactionCategory.allCases, buttons).compactMap { $0.1.state == .on ? $0.0 : nil }; sourceLabel.stringValue = "Redact: " + draft.redactionCategories.map(\.title).joined(separator: ", ") }
    }
    private func chooseFolder() {
        let p = NSOpenPanel(); p.canChooseFiles = false; p.canChooseDirectories = true; p.canCreateDirectories = true
        if p.runModal() == .OK, let url = p.url { do { draft.folderBookmark = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil); sourceLabel.stringValue = "Save folder: \(url.path)" } catch { QSUI.error(error) } }
    }
    private func preview() {
        guard let item = coordinator.selected else { coordinator.report("Choose a clipboard item first."); return }
        syncFields(); let snapshot = draft
        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await QSWorkflowExecutor.preview(snapshot, item: item)
                let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 430), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false); w.title = "Workflow preview · no effects applied"; w.isReleasedWhenClosed = false
                let content: NSView
                if let image = result.image { let v = QSPreviewImageView(); v.image = NSImage(data: image); v.imageScaling = .scaleProportionallyUpOrDown; content = v }
                else { let text = NSTextView(); text.isEditable = false; text.string = result.text ?? ""; text.font = .monospacedSystemFont(ofSize: 13, weight: .regular); let scroll = NSScrollView(); scroll.documentView = text; scroll.hasVerticalScroller = true; content = scroll }
                let layout = QSUI.stack([content, QSUI.label("Effects skipped: \(result.effects.map(\.title).joined(separator: ", "))", size: 12)]); content.heightAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true; content.widthAnchor.constraint(equalTo: layout.widthAnchor).isActive = true; QSUI.pin(layout, to: w.contentView!, inset: 15); w.center(); w.makeKeyAndOrderFront(nil); self.previewWindow = w
            } catch { self.coordinator.report(error.localizedDescription) }
        }
    }
}
