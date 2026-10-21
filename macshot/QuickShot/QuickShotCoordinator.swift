import Cocoa
import ApplicationServices

@MainActor
final class QSCoordinator: NSObject {
    static let shared = QSCoordinator()
    let store: QSClipboardStore
    let workflowStore: QSWorkflowStore
    let monitor: QSClipboardMonitor
    let pasteboard: NSPasteboard
    let shelves = NSHashTable<QSClipboardShelfView>.weakObjects()
    var items: [QSClipboardItem] = []
    var selected: QSClipboardItem?
    var workflows: [QSWorkflow] = QSWorkflow.presets
    var targetApp: NSRunningApplication?
    var pendingWrites = 0
    private var queuedClipboardBytes = 0
    var hasPendingWork: Bool { pendingWrites > 0 || workflowTask != nil }
    private var shelfWindow: QSWindowController?
    private var settingsWindow: QSClipboardSettingsController?
    private let prompt = QSCopyPromptController()
    private var imageTask: Task<Void, Never>?
    private var workflowTask: Task<Void, Never>?
    var onWorkflowsChanged: (() -> Void)?
    var onStatus: ((String) -> Void)?
    let directory: URL
    init(directory: URL? = nil, pasteboard: NSPasteboard = .general) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.directory = directory ?? support.appendingPathComponent("com.cameroncohen.QuickShot")
        store = QSClipboardStore(directory: self.directory.appendingPathComponent("Clipboard")); workflowStore = QSWorkflowStore(directory: self.directory)
        self.pasteboard = pasteboard
        monitor = QSClipboardMonitor(pasteboard: pasteboard)
        super.init(); prompt.coordinator = self
        monitor.onItem = { [weak self] item in self?.record(item, showPrompt: true) }
        monitor.onError = { [weak self] message in self?.report(message) }
    }
    func start() {
        monitor.paused = UserDefaults.standard.bool(forKey: "qsPaused")
        monitor.excludedApps = Set(UserDefaults.standard.stringArray(forKey: "qsExcludedApps") ?? [])
        Task { [weak self] in
            guard let self else { return }
            do { self.items = try await self.store.load(); self.workflows = try await self.workflowStore.load(); self.refresh() }
            catch { self.report(error.localizedDescription) }
        }
        if !UserDefaults.standard.bool(forKey: "qsRetentionNoticeSeen") {
            let alert = NSAlert(); alert.messageText = "QuickShot clipboard history"
            alert.informativeText = "QuickShot keeps copied text and images on this Mac. Password-manager concealed items are skipped, but ordinary text can still include secrets. Pause monitoring or exclude apps in Clipboard Settings. Nothing is uploaded."
            alert.addButton(withTitle: "Continue"); alert.runModal(); UserDefaults.standard.set(true, forKey: "qsRetentionNoticeSeen")
        }
        monitor.start()
    }
    func drain() async { monitor.stop(); prompt.close(); workflowTask?.cancel(); imageTask?.cancel(); await workflowTask?.value; await imageTask?.value; while pendingWrites > 0 { await Task.yield() }; await store.drain() }
    func record(_ item: QSClipboardItem, showPrompt: Bool = false, selectResult: Bool = false) {
        guard pendingWrites < 32, queuedClipboardBytes <= 67_108_864 - item.byteCount else { report("Clipboard history is busy. This item was skipped; the system clipboard is unchanged."); return }
        queuedClipboardBytes += item.byteCount
        pendingWrites += 1
        Task { [weak self] in
            guard let self else { return }; defer { self.pendingWrites -= 1; self.queuedClipboardBytes -= item.byteCount }
            do {
                self.items = try await self.store.insert(item)
                if self.selected == nil || selectResult { self.selected = self.items.first { $0.hash == item.hash && $0.kind == item.kind } }
                self.refresh()
                let defaults = UserDefaults.standard
                let types = defaults.stringArray(forKey: "qsPromptTypes") ?? ["script", "image", "json", "url"]
                if showPrompt, !defaults.bool(forKey: "qsPromptsDisabled"), types.contains(item.kind.rawValue) { self.prompt.show(self.items.first { $0.hash == item.hash && $0.kind == item.kind } ?? item) }
            } catch { self.report(error.localizedDescription) }
        }
    }
    func refresh() { shelves.allObjects.forEach { $0.refresh() }; shelfWindow?.renderSelection() }
    @discardableResult func select(_ item: QSClipboardItem) -> Bool {
        if selected?.id != item.id, shelfWindow?.canLeaveWorkspace() == false { refresh(); return false }
        selected = item; refresh(); return true
    }
    func showShelf() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { targetApp = front; (NSApp.delegate as? AppDelegate)?.rememberClipboardFocus(front) }
        if shelfWindow == nil { shelfWindow = QSWindowController(coordinator: self) }
        shelfWindow?.showWindow(nil); shelfWindow?.window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func showWorkflows() { showShelf(); shelfWindow?.showWorkflows() }
    func report(_ message: String) { onStatus?(message); if shelfWindow?.window?.isVisible != true { NSLog("QuickShot: %@", message); let a = NSAlert(); a.messageText = "QuickShot"; a.informativeText = message; a.runModal() } }
    func copy(_ item: QSClipboardItem, plain: Bool = false) {
        let pb = pasteboard; pb.clearContents()
        if let image = item.imageData, let rep = NSBitmapImageRep(data: image) {
            if let png = rep.representation(using: .png, properties: [:]) { pb.setData(png, forType: .png) }
            if let tiff = rep.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
        } else if let text = item.text { pb.setString(text, forType: .string); if !plain, let rtf = item.richData { pb.setData(rtf, forType: .rtf) } }
        else if !item.files.isEmpty { pb.writeObjects(item.files as [NSURL]) }
        pb.setString("derived", forType: NSPasteboard.PasteboardType("com.cameroncohen.quickshot.derived")); monitor.ownChange = pb.changeCount
        onStatus?("Copied \(item.kind.rawValue)")
    }
    func pasteSelected() {
        guard let item = selected else { return }; copy(item)
        let trusted = AXIsProcessTrusted()
        if !trusted { let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary; _ = AXIsProcessTrustedWithOptions(options); report("Copied. Enable Accessibility for QuickShot to paste automatically, or press Cmd+V yourself."); return }
        guard let target = targetApp, !target.isTerminated, target.processIdentifier != ProcessInfo.processInfo.processIdentifier else { report("Copied. The original destination is unavailable; paste manually."); return }
        shelfWindow?.window?.orderOut(nil); (NSApp.delegate as? AppDelegate)?.returnFocusIfNeeded(clipboardTarget: target)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self, weak target] in
            guard let self, let target, !target.isTerminated, QSPastePolicy.maySend(trusted: AXIsProcessTrusted(), target: target.processIdentifier, frontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier, own: ProcessInfo.processInfo.processIdentifier) else { self?.onStatus?("Copied; destination changed before paste."); return }
            guard let code = (UInt32(0)...UInt32(50)).first(where: { KeyboardShortcutMatcher.currentLayoutCharacter(for: $0)?.lowercased() == "v" }) else { self.onStatus?("Copied. No paste key is available in this keyboard layout; paste manually."); return }
            let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true), up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: false)
            down?.flags = .maskCommand; up?.flags = .maskCommand; down?.post(tap: .cghidEventTap); up?.post(tap: .cghidEventTap)
        }
    }
    func togglePin() {
        guard let item = selected else { return }; pendingWrites += 1
        Task { [weak self] in guard let self else { return }; defer { self.pendingWrites -= 1 }; do { self.items = try await self.store.setPinned(item.id, !item.pinned); self.selected = self.items.first { $0.id == item.id }; self.refresh() } catch { self.report(error.localizedDescription) } }
    }
    func deleteSelected() {
        guard let item = selected, QSUI.confirm("Delete clipboard item?", "This removes the item from QuickShot history. The source file and system clipboard are unchanged.", action: "Delete") else { return }
        pendingWrites += 1
        Task { [weak self] in guard let self else { return }; defer { self.pendingWrites -= 1 }; do { self.items = try await self.store.remove(item.id); self.selected = self.items.first; self.refresh() } catch { self.report(error.localizedDescription) } }
    }
    func save(_ item: QSClipboardItem, completion: ((Bool) -> Void)? = nil) {
        let panel = NSSavePanel(); panel.nameFieldStringValue = item.kind == .image ? "capture.png" : item.kind == .script ? "script.sh" : item.kind == .json ? "snippet.json" : "snippet.txt"
        guard panel.runModal() == .OK, let url = panel.url else { completion?(false); return }
        let payload = item.imageData ?? Data((item.text ?? item.files.map(\.path).joined(separator: "\n")).utf8)
        let access = url.startAccessingSecurityScopedResource(); pendingWrites += 1
        Task { [weak self] in
            guard let self else { if access { url.stopAccessingSecurityScopedResource() }; return }
            defer { self.pendingWrites -= 1; if access { url.stopAccessingSecurityScopedResource() } }
            do { try await Task.detached { try payload.write(to: url, options: .atomic) }.value; self.onStatus?("Saved \(url.lastPathComponent)"); completion?(true) }
            catch { self.report(error.localizedDescription); completion?(false) }
        }
    }
    func transform(_ transform: QSTextTransform, item: QSClipboardItem) {
        guard let text = item.text else { return }
        do { let result = try QSTransforms.text(transform, text); if transform == .validateJSON { onStatus?("JSON is valid") } else { record(try QSClipboardItem(text: result, source: "QuickShot · \(transform.title)"), selectResult: true) } } catch { report(error.localizedDescription) }
    }
    func imageAction(_ step: QSWorkflowStep, item: QSClipboardItem) {
        guard pendingWrites < 4 else { report("Image processing is busy. Try again after the current operation finishes."); return }
        imageTask?.cancel()
        pendingWrites += 1
        imageTask = Task { [weak self] in
            guard let self else { return }
            defer { self.pendingWrites -= 1 }
            do { let result = try await QSWorkflowExecutor.preview(QSWorkflow(name: step.title, input: .image, steps: [step]), item: item); try Task.checkCancellation(); if let text = result.text { self.record(try QSClipboardItem(text: text, source: "QuickShot OCR"), selectResult: self.selected?.id == item.id) }; if let data = result.image { self.record(try QSClipboardItem(image: data, source: "QuickShot · \(step.title)"), selectResult: self.selected?.id == item.id) } } catch { if !Task.isCancelled { self.report(error.localizedDescription) } }
        }
    }
    func captureCommitted(_ id: String) {
        guard let entry = ScreenshotHistory.shared.entries.first(where: { $0.id == id }) else { return }
        let url = ScreenshotHistory.shared.fileURL(for: entry)
        pendingWrites += 1
        Task { [weak self] in
            guard let self else { return }; defer { self.pendingWrites -= 1 }
            do { let data = try await Task.detached { try Data(contentsOf: url) }.value; self.record(try QSClipboardItem(image: data, source: "QuickShot capture", captureID: id)) }
            catch { self.report(error.localizedDescription) }
        }
    }
    func openImage(_ item: QSClipboardItem) {
        guard let data = item.imageData else { return }
        Task { [weak self] in
            guard self != nil else { return }
            if let id = item.captureID, let entry = ScreenshotHistory.shared.entries.first(where: { $0.id == id }) {
                let url = ScreenshotHistory.shared.fileURL(for: entry)
                let savedHash = await Task.detached { (try? Data(contentsOf: url)).map(QSClipboardItem.digest) }.value
                let unchanged = Self.editableOutputUnchanged(entry, verifiedURL: url, history: ScreenshotHistory.shared)
                let matching = unchanged && QSCaptureLink(id: id, hash: savedHash ?? "", committed: savedHash != nil).editableID(for: item.hash) != nil
                let editable = matching ? ScreenshotHistory.shared.loadEditableCapture(for: entry) : nil
                if QSCaptureLink.canRestoreEditable(sidecarsValid: editable != nil, matchingRevision: matching), let editable {
                    DetachedEditorWindowController.open(image: editable.rawImage, annotations: editable.annotations, historyEntryID: id, editState: editable.editState); return
                }
            }
            if let image = NSImage(data: data) { DetachedEditorWindowController.open(image: image, disableBeautify: true) }
        }
    }
    static func editableOutputUnchanged(_ entry: HistoryEntry, verifiedURL: URL, history: ScreenshotHistory) -> Bool {
        guard let current = history.entries.first(where: { $0.id == entry.id }) else { return false }
        // The main actor cannot publish another revision between this check and
        // synchronous editable-sidecar loading. Bind it to the bytes actually read.
        return QSCaptureLink.sameRevision(verified: entry.revision, current: current.revision)
            && history.fileURL(for: current) == verifiedURL
    }
    func saveWorkflow(_ definition: QSWorkflow, completion: ((Bool) -> Void)? = nil) {
        do { try QSWorkflowValidator.validate(definition) } catch { report(error.localizedDescription); completion?(false); return }
        pendingWrites += 1
        Task { [weak self] in guard let self else { return }; defer { self.pendingWrites -= 1 }; do { self.workflows = try await self.workflowStore.upsert(definition); self.onWorkflowsChanged?(); self.onStatus?("Workflow saved"); completion?(true) } catch { self.report(error.localizedDescription); completion?(false) } }
    }
    func openReference(_ item: QSClipboardItem) throws {
        if let text = item.text, QSTransforms.safeURL(text), let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) { guard NSWorkspace.shared.open(url) else { throw QSError.message("Could not open this URL.") } }
        else if !item.files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(item.files) }
        else { throw QSError.message("Only HTTP/HTTPS links or explicit file references can be opened.") }
    }
}

extension QSCoordinator {
    func cancelWorkflow() { workflowTask?.cancel(); onStatus?("Cancellation requested. Completed effects remain in place.") }
    func runWorkflow(_ definition: QSWorkflow, item: QSClipboardItem) {
        guard workflowTask == nil else { report("A workflow is already running."); return }
        do { try QSWorkflowValidator.validate(definition) } catch { report(error.localizedDescription); return }
        guard QSUI.confirm("Run \(definition.name)?", definition.steps.map(\.title).joined(separator: " → ") + "\nEffects apply only when you choose Run.", action: "Run") else { return }
        var savedURL: URL?
        workflowTask = Task { [weak self] in
            guard let self else { return }; defer { self.workflowTask = nil }
            do {
                _ = try await QSWorkflowRunner.run(definition, item: item) { [weak self] step, current in
                    guard let self else { throw CancellationError() }
                    switch step {
                    case .copy: self.copy(current)
                    case .save:
                        let folder = try self.workflowFolder(definition)
                        let scoped = folder.startAccessingSecurityScopedResource(); defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
                        let ext = current.imageData != nil ? "png" : current.kind == .json ? "json" : current.kind == .script ? "sh" : "txt"
                        let file = folder.appendingPathComponent("quickshot-" + UUID().uuidString + "." + ext)
                        let payload = current.imageData ?? Data((current.text ?? "").utf8)
                        try await Task.detached { try payload.write(to: file, options: .atomic) }.value; savedURL = file
                    case .copyPath:
                        guard let url = savedURL else { throw QSError.message("No saved file is available.") }
                        let path = try QSClipboardItem(text: url.path, source: "QuickShot saved path"); self.copy(path); return path
                    case .open: if let url = savedURL { guard NSWorkspace.shared.open(url) else { throw QSError.message("Could not open saved file.") } } else { try self.openReference(current) }
                    case .reviewScript:
                        self.showShelf()
                        guard self.shelfWindow?.showScript(current) == true else { throw CancellationError() }
                        self.selected = current; self.refresh()
                    default: throw QSError.message("Unsupported workflow effect.")
                    }
                    return current
                }
                self.onStatus?("Workflow completed")
            } catch is QSWorkflowAwaitingReview { self.onStatus?("Workflow awaiting script review. Use Review & Run to review the exact script; the script has not run. Earlier workflow effects remain in place.") } catch { if Task.isCancelled { self.onStatus?(error.localizedDescription) } else { self.report(error.localizedDescription) } }
        }
    }
    private func workflowFolder(_ definition: QSWorkflow) throws -> URL {
        if let bookmark = definition.folderBookmark { var stale = false; if let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale), !stale { return url } }
        let p = NSOpenPanel(); p.canChooseFiles = false; p.canChooseDirectories = true; p.canCreateDirectories = true; p.message = "Choose the workflow save folder. A missing or stale bookmark needs renewed access."
        guard p.runModal() == .OK, let url = p.url else { throw CancellationError() }; return url
    }
    func showSettings() {
        if settingsWindow == nil {
            settingsWindow = QSClipboardSettingsController(coordinator: self)
        }
        settingsWindow?.showWindow(nil)
        settingsWindow?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

@MainActor
private final class QSClipboardSettingsController: NSWindowController, NSWindowDelegate {
    private weak var coordinator: QSCoordinator?
    private let pause = NSButton(checkboxWithTitle: "Keep clipboard history paused", target: nil, action: nil)
    private let prompts = NSButton(checkboxWithTitle: "Show copy prompt", target: nil, action: nil)
    private var typeButtons: [QSKind: NSButton] = [:]
    private let excluded = NSTextField()
    private let storage = QSUI.label("", size: 12)

    init(coordinator: QSCoordinator) {
        self.coordinator = coordinator
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 420),
                              styleMask: [.titled, .closable],
                              backing: .buffered,
                              defer: false)
        window.title = "QuickShot Settings · Clipboard"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        window.center()
        build()
        load()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        guard let content = window?.contentView else { return }
        content.wantsLayer = true
        content.layer?.backgroundColor = QuickShotTheme.main.cgColor

        let title = QSUI.label("Clipboard", size: 22, bold: true)
        title.textColor = QuickShotTheme.primaryText
        let subtitle = QSUI.label("Control local history, copy prompts and excluded apps.", size: 13)

        let historyCard = card([
            pause,
            storage
        ])

        prompts.state = .on
        let promptStack = NSStackView()
        promptStack.orientation = .horizontal
        promptStack.spacing = 8
        for kind in [QSKind.image, .script, .json, .url, .text] {
            let button = NSButton(checkboxWithTitle: kind.rawValue.capitalized, target: nil, action: nil)
            button.font = QuickShotTheme.Font.body
            button.contentTintColor = QuickShotTheme.accent
            typeButtons[kind] = button
            promptStack.addArrangedSubview(button)
        }
        let promptCard = card([
            prompts,
            QSUI.label("Prompt for", size: 12, bold: true),
            promptStack
        ])

        excluded.placeholderString = "com.example.App, com.apple.Terminal"
        excluded.font = QuickShotTheme.Font.body
        excluded.textColor = QuickShotTheme.primaryText
        excluded.backgroundColor = QuickShotTheme.composer
        excluded.isBezeled = true
        let excludedCard = card([
            QSUI.label("Excluded application bundle IDs", size: 12, bold: true),
            excluded
        ])

        let save = QSButton("Save", symbol: "checkmark") { [weak self] in self?.save() }
        QuickShotTheme.stylePrimaryButton(save)
        let close = QSButton("Cancel") { [weak self] in self?.window?.close() }
        let footer = NSStackView(views: [NSView(), close, save])
        footer.orientation = .horizontal
        footer.spacing = 8
        footer.alignment = .centerY

        let stack = NSStackView(views: [title, subtitle, historyCard, promptCard, excludedCard, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 20, right: 24)
        for view in stack.arrangedSubviews { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        QSUI.pin(stack, to: content)
    }

    private func card(_ views: [NSView]) -> NSView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        let box = NSView()
        box.wantsLayer = true
        QuickShotTheme.configureCardLayer(box.layer)
        QSUI.pin(stack, to: box)
        return box
    }

    private func load() {
        guard let coordinator else { return }
        pause.state = coordinator.monitor.paused ? .on : .off
        prompts.state = UserDefaults.standard.bool(forKey: "qsPromptsDisabled") ? .off : .on
        let selected = Set(UserDefaults.standard.stringArray(forKey: "qsPromptTypes") ?? ["script", "image", "json", "url"])
        for (kind, button) in typeButtons {
            button.state = selected.contains(kind.rawValue) ? .on : .off
        }
        excluded.stringValue = coordinator.monitor.excludedApps.sorted().joined(separator: ", ")
        let bytes = coordinator.items.filter(\.pinned).reduce(0) { $0 + $1.byteCount }
        storage.stringValue = "Pinned storage: \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))"
    }

    private func save() {
        guard let coordinator else { return }
        coordinator.monitor.paused = pause.state == .on
        coordinator.monitor.excludedApps = Set(excluded.stringValue.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty })
        let types = typeButtons.compactMap { kind, button in button.state == .on ? kind.rawValue : nil }
        UserDefaults.standard.set(coordinator.monitor.paused, forKey: "qsPaused")
        UserDefaults.standard.set(Array(coordinator.monitor.excludedApps), forKey: "qsExcludedApps")
        UserDefaults.standard.set(prompts.state != .on, forKey: "qsPromptsDisabled")
        UserDefaults.standard.set(types, forKey: "qsPromptTypes")
        coordinator.onStatus?("Clipboard settings saved")
        window?.close()
    }
}

extension QSCoordinator {
    func removeWorkflow(_ definition: QSWorkflow) {
        guard QSUI.confirm("Delete this workflow?", definition.name, action: "Delete") else { return }
        pendingWrites += 1
        Task { [weak self] in guard let self else { return }; defer { self.pendingWrites -= 1 }; do { self.workflows = try await self.workflowStore.remove(definition.id); self.onWorkflowsChanged?(); self.onStatus?("Workflow deleted") } catch { self.report(error.localizedDescription) } }
    }
}
