import Cocoa

@MainActor
final class QSScriptWorkspaceController: NSView, NSTextViewDelegate {
    private let coordinator: QSCoordinator
    private let item: QSClipboardItem
    private var lastOutputText: String
    private var document: QSScriptDocument
    private let editor = ScopedUndoTextView()
    private let interpreter = NSPopUpButton()
    private let folder = QSUI.label("Choose a working folder before running")
    private var directoryURL: URL?
    private var trustedExecutable: String?
    private var trustedExecutableURL: URL?
    init(item: QSClipboardItem, coordinator: QSCoordinator) {
        self.item = item; self.coordinator = coordinator; lastOutputText = item.text ?? ""; document = QSScriptDocument(text: item.text ?? "")
        super.init(frame: .zero)
        editor.string = document.text; editor.font = .monospacedSystemFont(ofSize: 13, weight: .regular); editor.isRichText = false; editor.allowsUndo = true; editor.delegate = self; editor.textContainerInset = NSSize(width: 16, height: 16); editor.textColor = .labelColor; editor.backgroundColor = .textBackgroundColor
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.documentView = editor
        editor.isVerticallyResizable = true; editor.isHorizontallyResizable = false; editor.textContainer?.widthTracksTextView = true
        interpreter.addItems(withTitles: ["Choose interpreter…", "/bin/zsh", "/bin/bash", "/bin/sh", "/usr/bin/python3", "Choose executable…"]); interpreter.selectItem(withTitle: document.interpreter.isEmpty ? "Choose interpreter…" : document.interpreter)
        interpreter.target = self; interpreter.action = #selector(interpreterChanged)
        let argScroll = NSScrollView(); let argEditor = ScopedUndoTextView(); argEditor.string = "[]"; argEditor.isRichText = false; argEditor.font = .monospacedSystemFont(ofSize: 12, weight: .regular); argScroll.documentView = argEditor; argScroll.hasVerticalScroller = true; argScroll.heightAnchor.constraint(equalToConstant: 75).isActive = true
        let choose = QSButton("Choose working folder…", symbol: "folder") { [weak self] in self?.chooseFolder() }
        let review = QSButton("Review & Run", symbol: "play") { [weak self, weak argEditor] in
            guard let self else { return }
            do { self.document.arguments = try QSScriptArguments.parse(argEditor?.string ?? "[]"); self.run() } catch { QSUI.error(error) }
        }
        review.isPrimary = true
        let notice = QSUI.label("Terminal runs with your user account access, outside QuickShot’s sandbox. Each run requires review.", size: 12)
        let side = QSUI.stack([QSUI.label("Run configuration", size: 16, bold: true), QSUI.field("Interpreter", interpreter), QSUI.field("Arguments · JSON string array", argScroll), choose, folder, notice, NSView()], spacing: 12)
        [folder, notice].forEach { $0.widthAnchor.constraint(equalTo: side.widthAnchor).isActive = true }
        let inspector = QSUI.wrapped(side, inset: 18)
        QSUI.surface(inspector, color: QSTheme.linen)
        inspector.widthAnchor.constraint(equalToConstant: 280).isActive = true
        let documentBody = QSUI.stack([QSUI.label(item.title, size: 18, bold: true), scroll, QSUI.label("Original preserved · Copy or save to retain edits", size: 11)], spacing: 12)
        scroll.widthAnchor.constraint(equalTo: documentBody.widthAnchor).isActive = true
        let documentPane = QSUI.wrapped(documentBody, inset: 20)
        QSUI.surface(documentPane, color: NSColor.textBackgroundColor)
        let main = QSUI.stack([documentPane, inspector], vertical: false, spacing: 0)
        [documentPane, inspector].forEach { $0.heightAnchor.constraint(equalTo: main.heightAnchor).isActive = true }
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 230).isActive = true
        let actions = QSUI.stack([
            QSButton("Copy script") { [weak self] in self?.copy() },
            QSButton("Save script…") { [weak self] in guard let self else { return }; do { var edited = try QSClipboardItem(text: self.editor.string, source: "QuickShot script"); edited.kind = .script; let text = self.editor.string; self.coordinator.save(edited) { [weak self] success in if success { self?.lastOutputText = text } } } catch { QSUI.error(error) } },
            QSButton("Restore original") { [weak self] in guard let self else { return }; self.document.restore(); self.editor.string = self.document.text; self.lastOutputText = self.document.original; self.editor.discardUndoHistory() },
            QSButton("Create workflow…") { [weak coordinator] in coordinator?.showWorkflows() }
        ], vertical: false)
        (actions.arrangedSubviews.first as? QSButton)?.isPrimary = true
        let commandRow = QSUI.stack([QSUI.label("Script editor", size: 16, bold: true), NSView(), review], vertical: false)
        let stack = QSUI.stack([commandRow, main, actions], spacing: 12)
        [commandRow, main, actions].forEach { $0.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        QSUI.pin(stack, to: self)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func textDidChange(_ notification: Notification) { document.text = editor.string; document.consumeReview() }
    private func copy() { do { let copy = try QSClipboardItem(text: editor.string, source: "QuickShot script"); coordinator.copy(copy); coordinator.record(copy); lastOutputText = editor.string } catch { QSUI.error(error) } }
    private func chooseFolder() { let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.prompt = "Use working folder"; if p.runModal() == .OK, let url = p.url { directoryURL = url; document.directory = url.path; folder.stringValue = url.path; document.consumeReview() } }
    func canLeave(discard: (String) -> Bool = QSUI.canDiscard) -> Bool {
        guard editor.string != lastOutputText else { return true }
        return discard("Discard unsaved script edits?")
    }
    func discardUndoHistory() { editor.discardUndoHistory() }
    @objc private func interpreterChanged() {
        document.consumeReview()
        guard interpreter.titleOfSelectedItem == "Choose executable…" else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.canChooseFiles = true; panel.prompt = "Trust this interpreter"
        guard panel.runModal() == .OK, let url = panel.url, FileManager.default.isExecutableFile(atPath: url.path) else { interpreter.selectItem(withTitle: document.interpreter.isEmpty ? "Choose interpreter…" : document.interpreter); return }
        trustedExecutable = url.path
        trustedExecutableURL = url
        if interpreter.numberOfItems > 6 { interpreter.removeItem(at: 5) }
        interpreter.insertItem(withTitle: url.path, at: 5); interpreter.selectItem(at: 5)
        document.interpreter = url.path
    }
    private func run() {
        guard let dir = directoryURL else { chooseFolder(); return }
        let access = QSScriptResourceAccess()
        access.include(dir)
        if let trustedExecutableURL { access.include(trustedExecutableURL) }
        var awaitingTerminal = false
        defer {
            if !awaitingTerminal { access.finish() }
            document.consumeReview()
        }
        document.text = editor.string; document.interpreter = interpreter.titleOfSelectedItem ?? "/bin/zsh"
        guard (QSTerminalLauncher.knownInterpreter(document.interpreter) || document.interpreter == trustedExecutable), FileManager.default.isExecutableFile(atPath: document.interpreter) else { QSUI.error(QSError.message("Choose a supported interpreter.")); return }
        let snapshot = document
        guard !snapshot.text.utf8.contains(0), !snapshot.arguments.contains(where: { $0.utf8.contains(0) }) else { QSUI.error(QSError.message("Remove NUL bytes from the script and arguments before running.")); return }
        let alert = NSAlert(); alert.messageText = "Run this exact script in Terminal?"
        alert.informativeText = "Interpreter: \(snapshot.interpreter)\nFolder: \(dir.path)\nArguments: \(snapshot.arguments.map { QSTerminalLauncher.quote($0) }.joined(separator: " "))\nTerminal has normal user account access."
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 230)); text.isEditable = false; text.font = .monospacedSystemFont(ofSize: 12, weight: .regular); text.string = snapshot.text
        let scroll = NSScrollView(frame: text.frame); scroll.documentView = text; scroll.hasVerticalScroller = true; alert.accessoryView = scroll
        alert.addButton(withTitle: "Run in Terminal"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }; document.review()
        let export = NSOpenPanel(); export.canChooseFiles = false; export.canChooseDirectories = true; export.canCreateDirectories = true; export.prompt = "Save script & launcher here"; export.message = "Choose a durable folder for the reviewed script and its Terminal launcher. These files remain after QuickShot closes."
        guard export.runModal() == .OK, let destination = export.url else { document.consumeReview(); return }
        access.include(destination)
        do {
            let stem = "quickshot-" + UUID().uuidString
            let script = destination.appendingPathComponent(stem + ".sh"), command = destination.appendingPathComponent(stem + ".command")
            try Data(snapshot.text.utf8).write(to: script, options: .atomic)
            try Data(QSTerminalLauncher.launcher(script: script, interpreter: snapshot.interpreter, arguments: snapshot.arguments, directory: dir.path).utf8).write(to: command, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: command.path)
            guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { throw QSError.message("Terminal is unavailable. Reviewed files were saved.") }
            let report: @MainActor @Sendable (Error?) -> Void = { [weak coordinator] error in
                if let error { coordinator?.report(error.localizedDescription) }
                else { coordinator?.onStatus?("Handed off to Terminal. Output and exit status appear there.") }
            }
            awaitingTerminal = true
            NSWorkspace.shared.open([command], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration()) { application, error in
                let launched = application != nil
                Task { @MainActor in
                    defer { access.finish() }
                    if let error {
                        report(QSError.message("Could not open the reviewed launcher in Terminal: \(error.localizedDescription) Reviewed files remain at \(destination.path)."))
                    } else if !launched {
                        report(QSError.message("Terminal did not accept the reviewed launcher. Reviewed files remain at \(destination.path)."))
                    } else {
                        report(nil)
                    }
                }
            }
        } catch { QSUI.error(error) }
    }
}

/// Keep selected locations accessible until Launch Services completes the
/// handoff, including when the editor is closed while Terminal is opening.
@MainActor
final class QSScriptResourceAccess {
    private var urls: [URL] = []
    private let begin: (URL) -> Bool
    private let end: (URL) -> Void

    init(begin: @escaping (URL) -> Bool = { $0.startAccessingSecurityScopedResource() },
         end: @escaping (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }) {
        self.begin = begin
        self.end = end
    }

    func include(_ url: URL) {
        guard !urls.contains(url), begin(url) else { return }
        urls.append(url)
    }

    func finish() {
        let granted = urls
        urls.removeAll()
        for url in granted.reversed() { end(url) }
    }
}
