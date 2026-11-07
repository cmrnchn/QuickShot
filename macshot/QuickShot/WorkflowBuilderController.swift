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
    private var libraryWindow: NSWindow?
    private let librarySearch = NSSearchField()
    private let libraryRows = NSStackView()
    private let previewHost = NSView()
    private let previewStatus = QSUI.label("Preview only · No clipboard or file changes", size: 11)
    private var previewGeneration = 0
    init(coordinator: QSCoordinator) {
        self.coordinator = coordinator; super.init(frame: .zero)
        input.addItems(withTitles: QSKind.allCases.map(\.rawValue)); name.stringValue = draft.name
        picker.addItems(withTitles: QSWorkflowStep.allCases.map(\.title))
        let presets = NSPopUpButton(); presets.addItems(withTitles: coordinator.workflows.map(\.name))
        coordinator.onWorkflowsChanged = { [weak self, weak presets] in
            guard let self, let presets else { return }
            presets.removeAllItems(); presets.addItems(withTitles: self.coordinator.workflows.map(\.name))
            if let index = self.coordinator.workflows.firstIndex(where: { $0.id == self.draft.id }) { presets.selectItem(at: index) }
            self.renderLibrary()
        }
        let choose = QSButton("Load") { [weak self, weak presets] in guard let self, let index = presets?.indexOfSelectedItem, self.coordinator.workflows.indices.contains(index), self.canLeave() else { return }; self.draft = self.coordinator.workflows[index]; self.savedState.didSave(self.draft); self.restoreFields(); self.renderSteps() }
        let fresh = QSButton("New") { [weak self] in guard let self, self.canLeave() else { return }; self.draft = QSWorkflow(name: "New workflow", input: self.coordinator.selected?.kind ?? .text, steps: [.copy]); self.restoreFields(); self.renderSteps() }
        let header = QSUI.stack([QSUI.label("Workflows", size: 20, bold: true), presets, choose, fresh, QSButton("Library…") { [weak self] in self?.showLibrary() }], vertical: false)
        let fields = QSUI.stack([QSUI.field("Name", name), QSUI.field("Accepts", input), prompt], vertical: false)
        steps.orientation = .vertical; steps.alignment = .leading; steps.spacing = 6
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.documentView = steps
        steps.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([steps.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor), steps.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor), steps.topAnchor.constraint(equalTo: scroll.contentView.topAnchor)])
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
        let add = QSButton("Add step") { [weak self, weak picker] in guard let self, let index = picker?.indexOfSelectedItem, QSWorkflowStep.allCases.indices.contains(index) else { return }; self.syncFields(); self.draft.steps.append(QSWorkflowStep.allCases[index]); self.renderSteps() }
        let folder = QSButton("Choose save folder…") { [weak self] in self?.chooseFolder() }
        let controls = QSUI.stack([picker, add], vertical: false)
        let options = QSUI.stack([QSUI.stack([QSUI.label("Maximum pixels", size: 12), dimension], vertical: false), QSButton("Redaction categories…") { [weak self] in self?.chooseRedactionCategories() }, folder], spacing: 8)
        dimension.widthAnchor.constraint(equalToConstant: 65).isActive = true
        let actions = QSUI.stack([
            QSButton("Save workflow") { [weak self] in guard let self else { return }; self.syncFields(); let snapshot = self.draft; self.coordinator.saveWorkflow(snapshot) { [weak self] success in if success { self?.savedState.didSave(snapshot) } } },
            QSButton("Delete workflow") { [weak self] in guard let self else { return }; self.coordinator.removeWorkflow(self.draft) },
            QSButton("Preview result") { [weak self] in self?.preview() },
            QSButton("Run workflow") { [weak self] in guard let self, let item = self.coordinator.selected else { return }; self.syncFields(); self.coordinator.runWorkflow(self.draft, item: item) },
            QSButton("Cancel run") { [weak coordinator] in coordinator?.cancelWorkflow() }
        ], vertical: false)
        let recipe = QSUI.stack([QSUI.label("Ordered steps", size: 16, bold: true), scroll, controls, options], spacing: 10)
        [scroll, controls].forEach { $0.widthAnchor.constraint(equalTo: recipe.widthAnchor).isActive = true }
        let recipePane = QSUI.scrollable(recipe, inset: 16)
        recipePane.widthAnchor.constraint(equalToConstant: 340).isActive = true
        QSUI.surface(recipePane, color: QSTheme.linen)
        QSUI.surface(previewHost, color: QSTheme.linen, radius: 10)
        previewHost.heightAnchor.constraint(greaterThanOrEqualToConstant: 170).isActive = true
        QSUI.pin(QSUI.label("Choose Preview result to inspect the selected item after processing."), to: previewHost, inset: 18)
        let preview = QSUI.stack([QSUI.label("Preview", size: 22, bold: true), previewHost, previewStatus, sourceLabel], spacing: 12)
        [previewHost, previewStatus, sourceLabel].forEach { $0.widthAnchor.constraint(equalTo: preview.widthAnchor).isActive = true }
        let previewPane = QSUI.wrapped(preview, inset: 20)
        QSUI.surface(previewPane, color: NSColor.textBackgroundColor)
        let body = QSUI.stack([recipePane, previewPane], vertical: false, spacing: 0)
        [recipePane, previewPane].forEach { $0.heightAnchor.constraint(equalTo: body.heightAnchor).isActive = true }
        let actionButtons = actions.arrangedSubviews
        actionButtons.forEach { actions.removeArrangedSubview($0); $0.removeFromSuperview() }
        (actionButtons.first(where: { ($0 as? QSButton)?.title == "Run workflow" }) as? QSButton)?.isPrimary = true
        let saveActions = QSUI.stack(Array(actionButtons.prefix(2)), vertical: false, spacing: 6)
        let runActions = QSUI.stack(Array(actionButtons.dropFirst(2)), vertical: false, spacing: 6)
        let footer = QSUI.stack([saveActions, NSView(), runActions], vertical: false)
        let stack = QSUI.stack([header, fields, body, footer], spacing: 10)
        [header, fields, body, footer].forEach { $0.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        QSUI.pin(stack, to: self); restoreFields(); renderSteps()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { libraryWindow?.close() }
    }
    func canLeave(discard: (String) -> Bool = QSUI.canDiscard) -> Bool {
        syncFields()
        return !savedState.isDirty(draft) || discard("Discard unsaved workflow changes?")
    }
    private func syncFields() { draft.name = name.stringValue; draft.input = QSKind(rawValue: input.titleOfSelectedItem ?? "text") ?? .text; draft.inPrompt = prompt.state == .on; draft.maximumDimension = min(8192, max(1, dimension.integerValue)) }
    private func restoreFields() { name.stringValue = draft.name; input.selectItem(withTitle: draft.input.rawValue); prompt.state = draft.inPrompt ? .on : .off; dimension.integerValue = draft.maximumDimension }
    private func renderSteps() {
        previewGeneration += 1
        previewHost.subviews.forEach { $0.removeFromSuperview() }
        QSUI.surface(previewHost, color: QSTheme.linen, radius: 10)
        QSUI.pin(QSUI.label("Choose Preview result to inspect this workflow."), to: previewHost, inset: 18)
        previewStatus.stringValue = "Preview only · No clipboard or file changes"
        steps.arrangedSubviews.forEach { steps.removeArrangedSubview($0); $0.removeFromSuperview() }
        for (i, step) in draft.steps.enumerated() {
            let row = QSUI.stack([QSUI.stack([QSUI.label("\(String(format: "%02d", i + 1))  \(step.title)", bold: true), QSUI.label(step.isEffect ? "Effect on Run only" : "Process a copy", size: 11)], spacing: 4),
                QSButton("↑") { [weak self] in guard let self, i > 0 else { return }; self.syncFields(); self.draft.steps.swapAt(i, i - 1); self.renderSteps() },
                QSButton("↓") { [weak self] in guard let self, i + 1 < self.draft.steps.count else { return }; self.syncFields(); self.draft.steps.swapAt(i, i + 1); self.renderSteps() },
                QSButton("Remove") { [weak self] in guard let self else { return }; self.syncFields(); self.draft.steps.remove(at: i); self.renderSteps() }
            ], vertical: false)
            let card = QSUI.wrapped(row, inset: 8)
            QSUI.surface(card, color: NSColor.textBackgroundColor, radius: 8)
            steps.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: steps.widthAnchor).isActive = true
        }
        sourceLabel.stringValue = "Selected: \(coordinator.selected?.title ?? "none") · Originals preserved"
    }
    private func showLibrary() {
        if let libraryWindow { renderLibrary(); libraryWindow.makeKeyAndOrderFront(nil); return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 450), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Workflow library"; window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 520, height: 300)
        librarySearch.placeholderString = "Search workflows…"; librarySearch.target = self; librarySearch.action = #selector(searchLibrary)
        libraryRows.orientation = .vertical; libraryRows.alignment = .leading; libraryRows.spacing = 10
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.documentView = libraryRows
        libraryRows.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([libraryRows.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor), libraryRows.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor), libraryRows.topAnchor.constraint(equalTo: scroll.contentView.topAnchor)])
        let layout = QSUI.stack([librarySearch, scroll], spacing: 12)
        [librarySearch, scroll].forEach { $0.widthAnchor.constraint(equalTo: layout.widthAnchor).isActive = true }
        QSUI.pin(layout, to: window.contentView!, inset: 20)
        libraryWindow = window; renderLibrary(); window.center(); window.makeKeyAndOrderFront(nil)
    }
    @objc private func searchLibrary() { renderLibrary() }
    private func renderLibrary() {
        libraryRows.arrangedSubviews.forEach { libraryRows.removeArrangedSubview($0); $0.removeFromSuperview() }
        let query = librarySearch.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let workflows = coordinator.workflows.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        for workflow in workflows {
            let summary = QSUI.stack([QSUI.label(workflow.name, size: 16, bold: true), QSUI.label(workflow.steps.map(\.title).joined(separator: " → "), size: 12)], spacing: 8)
            let open = QSButton("Open") { [weak self] in
                guard let self, self.canLeave() else { return }
                self.draft = workflow; self.savedState.didSave(workflow); self.restoreFields(); self.renderSteps(); self.libraryWindow?.orderOut(nil)
            }
            let row = QSUI.stack([summary, NSView(), open], vertical: false)
            let card = QSUI.wrapped(row, inset: 16)
            QSUI.surface(card, color: QSTheme.linen, radius: 8)
            libraryRows.addArrangedSubview(card); card.widthAnchor.constraint(equalTo: libraryRows.widthAnchor).isActive = true
        }
        if workflows.isEmpty { libraryRows.addArrangedSubview(QSUI.label("No workflows match this search.")) }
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
        previewGeneration += 1; let generation = previewGeneration
        previewStatus.stringValue = "Preparing preview…"
        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await QSWorkflowExecutor.preview(snapshot, item: item)
                guard generation == self.previewGeneration else { return }
                let content: NSView
                if let image = result.image { let v = QSPreviewImageView(); v.image = NSImage(data: image); v.imageScaling = .scaleProportionallyUpOrDown; content = v }
                else { let text = NSTextView(); text.isEditable = false; text.string = result.text ?? ""; text.font = .monospacedSystemFont(ofSize: 13, weight: .regular); text.textContainerInset = NSSize(width: 14, height: 14); text.isVerticallyResizable = true; text.textContainer?.widthTracksTextView = true; let scroll = NSScrollView(); scroll.documentView = text; scroll.hasVerticalScroller = true; content = scroll }
                self.previewHost.subviews.forEach { $0.removeFromSuperview() }
                QSUI.surface(self.previewHost, color: QSTheme.linen, radius: 10)
                QSUI.pin(content, to: self.previewHost, inset: 10)
                self.previewStatus.stringValue = result.effects.isEmpty ? "Preview only · No clipboard or file changes" : "Preview only · Effects skipped: " + result.effects.map(\.title).joined(separator: ", ")
            } catch { self.coordinator.report(error.localizedDescription) }
        }
    }
}
