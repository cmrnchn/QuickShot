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
    private var pasteGeneration = UUID()
    private var importingCaptures = Set<String>()
    private var recordingGroups = Set<String>()
    private var skippedCaptures = Set<String>()
    private var isObservingScreenshotHistory = false
    private var historyImport: Task<Void, Never>?
    var hasPendingWork: Bool { pendingWrites > 0 || workflowTask != nil || ocrTask != nil }
    private var historyWindow: QSHistoryShelfController?
    private var ocrTask: Task<Void, Never>?
    private var failedOCR = Set<UUID>()
    private var shelfWindow: QSWindowController?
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
        super.init()
        monitor.onItem = { [weak self] item in self?.record(item) }
        monitor.onError = { [weak self] message in self?.report(message) }
    }
    func start() {
        monitor.paused = UserDefaults.standard.bool(forKey: "qsPaused")
        monitor.excludedApps = Set(UserDefaults.standard.stringArray(forKey: "qsExcludedApps") ?? [])
        Task { [weak self] in
            guard let self else { return }
            do { self.items = try await self.store.load(); self.workflows = try await self.workflowStore.load(); self.refresh(); self.includeScreenshotHistory(); self.scheduleOCR(delay: true) }
            catch { self.report(error.localizedDescription) }
        }
        if !UserDefaults.standard.bool(forKey: "qsRetentionNoticeSeen") {
            let alert = NSAlert(); alert.messageText = "QuickShot clipboard history"
            alert.informativeText = "QuickShot keeps copied text and images on this Mac. Password-manager concealed items are skipped, but ordinary text can still include secrets. Pause monitoring or exclude apps in Clipboard Settings. Uploads happen only when you choose an upload action."
            alert.addButton(withTitle: "Continue"); alert.runModal(); UserDefaults.standard.set(true, forKey: "qsRetentionNoticeSeen")
        }
        if !isObservingScreenshotHistory {
            isObservingScreenshotHistory = true
            NotificationCenter.default.addObserver(self, selector: #selector(screenshotHistoryDidChange),
                                                   name: ScreenshotHistory.didChange, object: ScreenshotHistory.shared)
        }
        monitor.start()
    }
    @objc private func screenshotHistoryDidChange() {
        // Keep the flattened scroll result as its own normal card alongside the
        // grouped viewport frames, without waiting for a relaunch.
        includeScreenshotHistory()
    }
    func drain() async { monitor.stop(); workflowTask?.cancel(); imageTask?.cancel(); ocrTask?.cancel(); historyImport?.cancel(); await ocrTask?.value; await workflowTask?.value; await imageTask?.value; await historyImport?.value; while pendingWrites > 0 { await Task.yield() }; await store.drain() }
    /// Vertical snaps from one scrolling capture. Stored as one group. The pasteboard is left alone, so the clipboard monitor does not split them into separate cards.
    func recordScrollGroup(pngs: [Data], groupID: String) {
        guard pngs.count > 1, !groupID.isEmpty, pendingWrites < 32,
              recordingGroups.insert(groupID).inserted else { return }
        let bytes = pngs.reduce(0) { $0 + $1.count }
        guard bytes <= 67_108_864 - queuedClipboardBytes else {
            recordingGroups.remove(groupID)
            pasteFeedback("The full scroll capture was saved. Its pages exceed the clipboard history queue limit.")
            return
        }
        pendingWrites += 1
        queuedClipboardBytes += bytes
        Task { [weak self] in
            guard let self else { return }
            defer {
                self.pendingWrites -= 1
                self.queuedClipboardBytes -= bytes
                self.recordingGroups.remove(groupID)
            }
            do {
                let now = Date()
                let group = try pngs.enumerated().map { index, png in
                    var item = try QSClipboardItem(image: png, source: "QuickShot capture")
                    item.groupID = groupID
                    item.date = now.addingTimeInterval(-Double(index) * 0.001)
                    return item
                }
                self.items = try await self.store.insertGroup(group, id: groupID)
                self.refresh()
                self.scheduleOCR()
            } catch {
                self.pasteFeedback(error.localizedDescription)
            }
        }
    }
    func record(_ item: QSClipboardItem, selectResult: Bool = false) {
        guard pendingWrites < 32, queuedClipboardBytes <= 67_108_864 - item.byteCount else { report("Clipboard history is busy. This item was skipped; the system clipboard is unchanged."); return }
        queuedClipboardBytes += item.byteCount
        pendingWrites += 1
        Task { [weak self] in
            guard let self else { return }; defer { self.pendingWrites -= 1; self.queuedClipboardBytes -= item.byteCount }
            do {
                self.items = try await self.store.insert(item)
                if self.selected == nil || selectResult { self.selected = self.items.first { $0.hash == item.hash && $0.kind == item.kind } }
                self.refresh(); self.scheduleOCR()
            } catch { self.report(error.localizedDescription) }
        }
    }
    func refresh() {
        if shelfWindow?.window?.isVisible == true, var item = selected, item.kind == .image, item.imageData == nil, let data = imageBytes(for: item) {
            item.imageData = data
            if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item }
            selected = item
        }
        shelves.allObjects.forEach { $0.refresh() }
        shelfWindow?.renderSelection()
    }
    @discardableResult func select(_ item: QSClipboardItem) -> Bool {
        if selected?.id != item.id, shelfWindow?.canLeaveWorkspace() == false { refresh(); return false }
        selected = item; refresh(); return true
    }
    func showShelf() {
        let front = NSWorkspace.shared.frontmostApplication
        if let front, front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            targetApp = front
            (NSApp.delegate as? AppDelegate)?.rememberClipboardFocus(front)
        } else if historyWindow?.window?.isVisible != true {
            targetApp = nil
        }
        if historyWindow == nil { historyWindow = QSHistoryShelfController(coordinator: self) }
        historyWindow?.present()
    }
    func setShelfMenuTracking(_ tracking: Bool) { historyWindow?.setMenuTracking(tracking) }
    func beginShelfDrag() { historyWindow?.beginDrag() }
    func concealShelfForDrag() { historyWindow?.concealForDrag() }
    func endShelfDrag() { historyWindow?.finishDrag() }
    /// Adds screenshot-history captures that are not already clipboard cards, as pictures.
    /// Reads run one at a time so a long history does not flood memory or the write cap.
    func includeScreenshotHistory() {
        let present = Set(items.compactMap(\.captureID)).union(importingCaptures).union(skippedCaptures)
        let missing = QSHistoryLayout.missingCaptureIDs(historyIDs: ScreenshotHistory.shared.entries.map(\.id), presentCaptureIDs: present)
        let fresh = missing.filter { importingCaptures.insert($0).inserted }
        guard !fresh.isEmpty else { return }
        let previous = historyImport
        historyImport = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            for id in fresh {
                if Task.isCancelled { break }
                await self.importCapture(id)
            }
            self.refresh()
            self.scheduleOCR()
        }
    }
    func imageURL(for item: QSClipboardItem) -> URL? {
        guard let name = item.imageFile else { return nil }
        return directory.appendingPathComponent("Clipboard").appendingPathComponent(name)
    }
    func imageBytes(for item: QSClipboardItem) -> Data? {
        if let data = item.imageData { return data }
        guard let url = imageURL(for: item) else { return nil }
        return try? Data(contentsOf: url)
    }
    private func showWorkspace() {
        if shelfWindow == nil { shelfWindow = QSWindowController(coordinator: self) }
        shelfWindow?.showWindow(nil); shelfWindow?.window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func showWorkflows() { showWorkspace(); shelfWindow?.showWorkflows() }
    func openSelectedEditor() {
        guard let item = selected else { return }
        historyWindow?.window?.orderOut(nil)
        if item.kind == .image { openImage(item) }
        else { showWorkspace(); shelfWindow?.renderSelection() }
    }
    func copyRecognizedText() {
        guard let item = selected, let text = item.ocrText ?? item.text, !text.isEmpty else { onStatus?("No recognized text is available yet."); return }
        do { copy(try QSClipboardItem(text: text, source: "QuickShot on-device OCR"), plain: true) } catch { report(error.localizedDescription) }
    }
    var pendingOCRCount: Int { items.filter { $0.kind == .image && $0.ocrText == nil && !failedOCR.contains($0.id) }.count }
    var failedOCRCount: Int { items.filter { failedOCR.contains($0.id) }.count }
    func scheduleOCR(delay: Bool = false) {
        guard ocrTask == nil else { return }
        ocrTask = Task { [weak self] in
            if delay { try? await Task.sleep(nanoseconds: 6_000_000_000) }
            guard let self else { return }
            defer { self.ocrTask = nil }
            var changed = false
            while !Task.isCancelled, let item = self.items.first(where: { $0.kind == .image && $0.ocrText == nil && !self.failedOCR.contains($0.id) }) {
                let data: Data?
                if let inline = item.imageData { data = inline } else { data = await self.imageBytesOffMain(item) }
                guard let data else { self.failedOCR.insert(item.id); continue }
                do {
                    let job = QSOnDeviceOCRJob()
                    let worker = Task.detached(priority: .utility) { try job.recognize(data) }
                    let text = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { job.cancel(); worker.cancel() })
                    try Task.checkCancellation()
                    self.items = try await self.store.setOCR(item.id, hash: item.hash, text: String(text.prefix(250_000)))
                    if self.selected?.id == item.id { self.selected = self.items.first { $0.id == item.id } }
                    changed = true
                    await Task.yield()
                } catch {
                    if Task.isCancelled { return }
                    self.failedOCR.insert(item.id); self.onStatus?("On-device OCR failed for one image. The original image is preserved.")
                }
            }
            if changed { self.refresh() }
        }
    }
    private func imageBytesOffMain(_ item: QSClipboardItem) async -> Data? {
        guard let url = imageURL(for: item) else { return nil }
        return try? await Task.detached(priority: .utility) { try Data(contentsOf: url) }.value
    }
    func report(_ message: String) { onStatus?(message); if shelfWindow?.window?.isVisible != true { NSLog("QuickShot: %@", message); let a = NSAlert(); a.messageText = "QuickShot"; a.informativeText = message; a.runModal() } }
    @discardableResult
    func copy(_ item: QSClipboardItem, plain: Bool = false) -> Bool {
        copyMany([item], plain: plain)
    }

    @discardableResult
    func copyMany(_ items: [QSClipboardItem], plain: Bool = false) -> Bool {
        guard !items.isEmpty else { return false }
        var writers: [NSPasteboardItem] = []
        let marker = NSPasteboard.PasteboardType("com.cameroncohen.quickshot.derived")
        for item in items {
            let writer = NSPasteboardItem()
            if item.kind == .image {
                guard let image = imageBytes(for: item), let rep = NSBitmapImageRep(data: image),
                      let png = rep.representation(using: .png, properties: [:]),
                      writer.setData(png, forType: .png) else {
                    copyFailure("A selected image could not be loaded. The clipboard is unchanged.")
                    return false
                }
                if let tiff = rep.tiffRepresentation { writer.setData(tiff, forType: .tiff) }
            } else if let text = item.text {
                writer.setString(text, forType: .string)
                if !plain, let rtf = item.richData { writer.setData(rtf, forType: .rtf) }
                if !plain, let html = item.htmlData { writer.setData(html, forType: .html) }
                if !plain, item.kind == .url, let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    writer.setString(url.absoluteString, forType: .URL)
                }
            } else if !item.files.isEmpty {
                for (index, url) in item.files.enumerated() {
                    let file = NSPasteboardItem()
                    file.setString(url.absoluteString, forType: .fileURL)
                    file.setString(index == 0 ? item.files.map(\.path).joined(separator: "\n") : url.path, forType: .string)
                    file.setString("derived", forType: marker)
                    writers.append(file)
                }
                continue
            } else {
                copyFailure("A selected item is unavailable. The clipboard is unchanged.")
                return false
            }
            writer.setString("derived", forType: marker)
            writers.append(writer)
        }
        pasteboard.clearContents()
        guard pasteboard.writeObjects(writers) else {
            copyFailure("macOS could not write to the clipboard.")
            return false
        }
        monitor.ownChange = pasteboard.changeCount
        onStatus?(items.count == 1 ? "Copied \(items[0].kind.rawValue)" : "Copied \(items.count) items")
        return true
    }
    /// `plain` nil follows the shelf setting combined with Shift. `true` always strips formatting.
    func pasteSelected(item explicit: QSClipboardItem? = nil, plain requestedPlain: Bool? = nil) {
        guard let item = explicit ?? selected else { return }
        deliver([item], requestedPlain: requestedPlain)
    }
    func pasteItems(_ items: [QSClipboardItem], plain requestedPlain: Bool? = nil) {
        guard !items.isEmpty else { return }
        deliver(items, requestedPlain: requestedPlain)
    }
    private func deliver(_ items: [QSClipboardItem], requestedPlain: Bool?) {
        pasteGeneration = UUID()
        let shift = NSEvent.modifierFlags.contains(.shift)
        let always = UserDefaults.standard.bool(forKey: QSPastePolicy.alwaysPlainDefaultsKey)
        let strip = requestedPlain ?? QSPastePolicy.stripsFormatting(alwaysPlain: always, shiftHeld: shift)
        if QSPastePolicy.pastesImagesOneByOne(items.map { $0.kind == .image }) {
            deliverImagesOneByOne(items)
            return
        }
        guard copyMany(items, plain: strip) else { return }
        let written = pasteboard.changeCount
        guard let target = targetApp, !target.isTerminated, target.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            report("Copied. The original destination is unavailable; paste manually.")
            return
        }
        returnFocus(to: target)
        guard AXIsProcessTrusted() else {
            pasteFeedback("Copied. Press Cmd+V in the destination, or grant QuickShot Accessibility for automatic paste.")
            return
        }
        let token = UUID()
        pasteGeneration = token
        schedulePaste(written: written, token: token, target: target, delay: 0.15, then: nil)
    }
    /// Each picture gets its own copy and Cmd-V. A multi-image pasteboard only pastes the first picture in most apps.
    private func deliverImagesOneByOne(_ items: [QSClipboardItem]) {
        let trusted = AXIsProcessTrusted()
        guard trusted, let target = targetApp, !target.isTerminated, target.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            guard copyMany(items) else { return }
            if let target = targetApp, !target.isTerminated, target.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                returnFocus(to: target)
            }
            pasteFeedback("Copied \(items.count) pictures. Paste manually in the destination.")
            return
        }
        returnFocus(to: target)
        let token = UUID()
        pasteGeneration = token
        pasteNextImage(items, index: 0, token: token, target: target)
    }
    private func pasteNextImage(_ items: [QSClipboardItem], index: Int, token: UUID, target: NSRunningApplication) {
        guard pasteGeneration == token, items.indices.contains(index) else { return }
        guard copy(items[index]) else { return }
        let written = pasteboard.changeCount
        let delay: TimeInterval = index == 0 ? 0.15 : 0.12
        schedulePaste(written: written, token: token, target: target, delay: delay) { [weak self, weak target] in
            guard let self, let target else { return }
            self.onStatus?("Pasted \(index + 1) of \(items.count)")
            guard index + 1 < items.count else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self, weak target] in
                guard let self, let target else { return }
                guard self.pasteGeneration == token else { return }
                guard self.pasteboard.changeCount == written,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier else {
                    self.pasteFeedback("Stopped pasting pictures because the clipboard or destination changed.")
                    return
                }
                self.pasteNextImage(items, index: index + 1, token: token, target: target)
            }
        }
    }
    private func returnFocus(to target: NSRunningApplication) {
        historyWindow?.window?.orderOut(nil)
        shelfWindow?.window?.orderOut(nil)
        if let delegate = NSApp.delegate as? AppDelegate {
            delegate.returnFocusIfNeeded(clipboardTarget: target)
        } else {
            target.activate()
        }
    }

    private func copyFailure(_ message: String) {
        if let window = historyWindow?.window, window.isVisible {
            let alert = NSAlert()
            alert.messageText = "Copy failed"
            alert.informativeText = message
            alert.beginSheetModal(for: window)
        } else {
            pasteFeedback(message)
        }
    }

    private func pasteFeedback(_ message: String) {
        onStatus?(message)
        NSLog("QuickShot: %@", message)
        NSSound.beep()
    }

    private func schedulePaste(written: Int, token: UUID, target: NSRunningApplication, delay: TimeInterval, retries: Int = 14, then: (() -> Void)?) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak target] in
            guard let self, self.pasteGeneration == token else { return }
            guard self.pasteboard.changeCount == written else {
                self.pasteFeedback("Copied; clipboard changed before paste.")
                return
            }
            let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let own = ProcessInfo.processInfo.processIdentifier
            guard let target, !target.isTerminated, AXIsProcessTrusted() else {
                self.pasteFeedback("Copied. Automatic paste is unavailable; paste manually.")
                return
            }
            if frontmost != target.processIdentifier, retries > 0, frontmost == own || frontmost == nil {
                self.schedulePaste(written: written, token: token, target: target, delay: 0.05, retries: retries - 1, then: then)
                return
            }
            guard QSPastePolicy.maySend(trusted: true, target: target.processIdentifier, frontmost: frontmost, own: own),
                  let code = (UInt32(0)...UInt32(50)).first(where: { KeyboardShortcutMatcher.currentLayoutCharacter(for: $0)?.lowercased() == "v" }),
                  let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: false) else {
                self.pasteFeedback("Copied. Automatic paste could not reach the destination; paste manually.")
                return
            }
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.postToPid(target.processIdentifier)
            up.postToPid(target.processIdentifier)
            then?()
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
        let payload = imageBytes(for: item) ?? Data((item.text ?? item.files.map(\.path).joined(separator: "\n")).utf8)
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
    /// One screenshot file becomes one Picture card. Failures stay quiet so a bulk import does not raise a modal.
    private func importCapture(_ id: String) async {
        defer { importingCaptures.remove(id) }
        guard let entry = ScreenshotHistory.shared.entries.first(where: { $0.id == id }) else { return }
        let url = ScreenshotHistory.shared.fileURL(for: entry)
        do {
            let data = try await Task.detached(priority: .utility) { try Data(contentsOf: url) }.value
            let item = try QSClipboardItem(image: data, source: "QuickShot capture", captureID: id)
            guard pendingWrites < 32, queuedClipboardBytes <= 67_108_864 - item.byteCount else { return }
            queuedClipboardBytes += item.byteCount
            pendingWrites += 1
            defer { pendingWrites -= 1; queuedClipboardBytes -= item.byteCount }
            items = try await store.insert(item)
        } catch {
            skippedCaptures.insert(id)
        }
    }
    func captureCommitted(_ id: String, announceFailure: Bool = true) {
        guard importingCaptures.insert(id).inserted else { return }
        guard let entry = ScreenshotHistory.shared.entries.first(where: { $0.id == id }) else { importingCaptures.remove(id); return }
        let url = ScreenshotHistory.shared.fileURL(for: entry)
        pendingWrites += 1
        Task { [weak self] in
            guard let self else { return }
            defer { self.pendingWrites -= 1; self.importingCaptures.remove(id) }
            do { let data = try await Task.detached { try Data(contentsOf: url) }.value; self.record(try QSClipboardItem(image: data, source: "QuickShot capture", captureID: id)) }
            catch { if announceFailure { self.report(error.localizedDescription) } }
        }
    }
    func openImage(_ item: QSClipboardItem) {
        guard let data = imageBytes(for: item) else { return }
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
                        let bytes = self.imageBytes(for: current)
                        let ext = bytes != nil ? "png" : current.kind == .json ? "json" : current.kind == .script ? "sh" : "txt"
                        let file = folder.appendingPathComponent("quickshot-" + UUID().uuidString + "." + ext)
                        let payload = bytes ?? Data((current.text ?? "").utf8)
                        try await Task.detached { try payload.write(to: file, options: .atomic) }.value; savedURL = file
                    case .copyPath:
                        guard let url = savedURL else { throw QSError.message("No saved file is available.") }
                        let path = try QSClipboardItem(text: url.path, source: "QuickShot saved path"); self.copy(path); return path
                    case .open: if let url = savedURL { guard NSWorkspace.shared.open(url) else { throw QSError.message("Could not open saved file.") } } else { try self.openReference(current) }
                    case .reviewScript:
                        self.showWorkspace()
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
        #if QUICKSHOT
        SettingsWindowController.requestedQuickShotTab = "clipboard"
        (NSApp.delegate as? AppDelegate)?.perform(NSSelectorFromString("openSettings"))
        return
        #endif
        let a = NSAlert(); a.messageText = "Clipboard settings"
        let pause = NSButton(checkboxWithTitle: "Pause clipboard monitoring", target: nil, action: nil); pause.state = monitor.paused ? .on : .off
        let plain = NSButton(checkboxWithTitle: "Always paste as plain text", target: nil, action: nil)
        plain.state = UserDefaults.standard.bool(forKey: QSPastePolicy.alwaysPlainDefaultsKey) ? .on : .off
        let excluded = NSTextField(string: monitor.excludedApps.sorted().joined(separator: ","))
        let bytes = items.filter(\.pinned).reduce(0) { $0 + $1.byteCount }
        let stack = QSUI.stack([pause, plain, QSUI.field("Excluded application bundle IDs (comma separated)", excluded), QSUI.label("Pinned storage: \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))\nShift swaps plain-text paste while History is open. Configure the History Panel shortcut in Preferences → General hotkeys.", size: 12)])
        stack.frame = NSRect(x: 0, y: 0, width: 460, height: 280); a.accessoryView = stack; a.addButton(withTitle: "Save"); a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn {
            monitor.paused = pause.state == .on; monitor.excludedApps = Set(excluded.stringValue.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
            UserDefaults.standard.set(monitor.paused, forKey: "qsPaused"); UserDefaults.standard.set(Array(monitor.excludedApps), forKey: "qsExcludedApps")
            UserDefaults.standard.set(plain.state == .on, forKey: QSPastePolicy.alwaysPlainDefaultsKey)
        }
    }
}

extension QSCoordinator {
    func removeWorkflow(_ definition: QSWorkflow) {
        guard QSUI.confirm("Delete this workflow?", definition.name, action: "Delete") else { return }
        pendingWrites += 1
        Task { [weak self] in guard let self else { return }; defer { self.pendingWrites -= 1 }; do { self.workflows = try await self.workflowStore.remove(definition.id); self.onWorkflowsChanged?(); self.onStatus?("Workflow deleted") } catch { self.report(error.localizedDescription) } }
    }
}
