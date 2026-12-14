#if QUICKSHOT
import Cocoa

/// Opt-in in-process UI probe. Uses generated images, an isolated pasteboard and
/// an explicit output folder; never starts the clipboard monitor or real effects.
@MainActor
final class QSProbeDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: QSCoordinator?
    private var controller: QSWindowController?
    private var historyController: QSHistoryShelfController?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        Task { @MainActor in
            do {
                let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!.appendingPathComponent("QuickShotProbe").appendingPathComponent(ProcessInfo.processInfo.environment["QS_PROBE_RUN_ID"] ?? UUID().uuidString)
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                print("QS_PROBE_RESULT=" + root.appendingPathComponent("result.txt").path)
                let pb = NSPasteboard(name: NSPasteboard.Name("QuickShotProbe-" + UUID().uuidString))
                let c = QSCoordinator(directory: root.appendingPathComponent("store"), pasteboard: pb); coordinator = c
                let image = try fixture()
                let png = try QSClipboardItem(image: image, source: "Generated fixture")
                let script = try QSClipboardItem(text: "#!/bin/zsh\n# Fixture only\nprintf '%s\\n' 'hello'", source: "Generated fixture")
                let text = try QSClipboardItem(text: "Capture, collect, and act on anything you copy.", source: "Generated fixture")
                let json = try QSClipboardItem(text: "{\"history\":\"local\",\"copyPrompt\":true}", source: "Generated fixture")
                for item in [json, text, script, png] { _ = try await c.store.insert(item) }
                c.items = try await c.store.load(); c.selected = png
                let history = QSHistoryShelfController(coordinator: c); historyController = history
                c.scheduleOCR()
                while c.hasPendingWork { try await Task.sleep(nanoseconds: 20_000_000) }
                guard c.items.first(where: { $0.id == png.id })?.ocrText?.contains("alex@example.com") == true else { throw QSError.message("Automatic on-device OCR was not attached to the image.") }
                for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                    history.window?.appearance = NSAppearance(named: appearance); history.present()
                    try snapshot(history.window, root.appendingPathComponent("wide-history-\(appearance.rawValue).png"))
                    let expected = QSHistoryLayout.frame(in: NSScreen.preferredVisibleFrame)
                    guard abs((history.window?.frame.width ?? 0) - expected.width) < 2 else { throw QSError.message("History width \(history.window?.frame.width ?? 0) does not span the screen (\(expected.width)).") }
                }
                guard !NSApp.windows.contains(where: { $0.isVisible && $0.title.contains("Editor") }) else { throw QSError.message("Selecting history opened an editor automatically.") }
                history.window?.orderOut(nil)
                let w = QSWindowController(coordinator: c); controller = w
                if ProcessInfo.processInfo.environment["QS_PROBE_MINIMUM"] == "1", let window = w.window { window.setFrame(NSRect(origin: window.frame.origin, size: window.minSize), display: false) }
                w.showWindow(nil); w.window?.makeKeyAndOrderFront(nil)
                for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                    w.window?.appearance = NSAppearance(named: appearance)
                    c.select(png); w.renderSelection(); try snapshot(w.window, root.appendingPathComponent("shelf-\(appearance.rawValue).png"))
                    c.select(script); w.renderSelection(); try snapshot(w.window, root.appendingPathComponent("script-\(appearance.rawValue).png"))
                    w.showWorkflows(); try snapshot(w.window, root.appendingPathComponent("workflow-\(appearance.rawValue).png"))
                    // Return through the real navigation action rather than a test-only reset API.
                    if let view = w.window?.contentView { findButton("Clipboard & actions", in: view)?.performClick(nil) }
                }
                var navigationFailures: [String] = []
                // Exercise real editable views and the same navigation guard used by workflows.
                c.selected = text; w.renderSelection()
                guard let normalEditor = findTextView(in: w.window!.contentView!) else { throw QSError.message("Text editor missing.") }
                normalEditor.string = "edited script content"
                findButton("Treat as script", in: w.window!.contentView!)?.performClick(nil)
                guard let scriptEditor = findTextView(in: w.window!.contentView!) else { throw QSError.message("Script editor missing.") }
                if scriptEditor.string != "edited script content" { navigationFailures.append("Treat as script lost current edits") }
                scriptEditor.string = "unsaved script edit"
                w.discardDecision = { _ in false }
                let navigated = w.showScript(script)
                if navigated || findTextView(in: w.window!.contentView!)?.string != "unsaved script edit" { navigationFailures.append("Keep editing was overridden by script navigation") }
                w.discardDecision = { _ in true }
                w.showWorkflows()
                if let name = findField("Share a clean capture", in: w.window!.contentView!) { name.stringValue = "Unsaved workflow draft" }
                w.discardDecision = { _ in false }
                if w.canLeaveWorkspace() { navigationFailures.append("Unsaved workflow was not protected") }
                guard navigationFailures.isEmpty else { throw QSError.message(navigationFailures.joined(separator: "; ")) }
                w.discardDecision = { _ in true }
                let duplicate = try QSClipboardItem(text: script.text!, source: "Repeated generated fixture")
                c.selected = text
                w.window?.orderOut(nil)
                history.window?.orderOut(nil)
                c.record(duplicate)
                while c.hasPendingWork { await Task.yield() }
                guard !NSApp.windows.contains(where: { $0.isVisible }) else { throw QSError.message("Copying opened a window without the shortcut.") }
                c.showShelf()
                guard history.window?.isVisible == false else { throw QSError.message("Probe history unexpectedly reopened.") }
                guard NSApp.windows.contains(where: { $0.isVisible && $0.title.contains("QuickShot · History") }) else { throw QSError.message("Explicit shelf action did not open history.") }
                let settings = SettingsWindowController()
                if ProcessInfo.processInfo.environment["QS_PROBE_MINIMUM"] == "1", let window = settings.window { window.setFrame(NSRect(origin: window.frame.origin, size: window.minSize), display: false) }
                for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                    settings.window?.appearance = NSAppearance(named: appearance)
                    for section in ["general", "clipboard", "capture", "shortcuts", "storage", "permissions", "tools", "recording", "about"] {
                        SettingsWindowController.requestedQuickShotTab = section
                        settings.showWindow()
                        try snapshot(settings.window, root.appendingPathComponent("settings-\(section)-\(appearance.rawValue).png"))
                    }
                }
                settings.close()
                var failures: [String] = []
                do {
                    let redacted = try await Task.detached { try QSTransforms.redact(image) }.value
                    let recognized = try await Task.detached { try QSTransforms.recognize(redacted) }.value
                    guard !recognized.contains("alex@example.com") else { throw QSError.message("Redacted text leaked into OCR.") }
                    var categoryWorkflow = QSWorkflow(name: "SSN only", input: .image, steps: [.redact, .copy]); categoryWorkflow.redactionCategories = [.ssn]
                    let categoryResult = try await QSWorkflowRunner.run(categoryWorkflow, item: png) { _, current in current }
                    guard let categoryImage = categoryResult.imageData, try QSTransforms.recognize(categoryImage).contains("alex@example.com") else { throw QSError.message("Workflow did not respect selected redaction categories.") }
                } catch { failures.append("Redaction: " + error.localizedDescription) }
                let preview = try await QSWorkflowExecutor.preview(QSWorkflow.presets[2], item: json)
                guard preview.text?.contains("history") == true else { throw QSError.message("JSON preview failed.") }
                let restored = try await QSClipboardStore(directory: root.appendingPathComponent("store/Clipboard")).load()
                guard restored.count == 4 else { throw QSError.message("Relaunch persistence failed.") }
                if let native = NSImage(data: image) {
                    let mark = Annotation(tool: .rectangle, startPoint: NSPoint(x: 200, y: 100), endPoint: NSPoint(x: 600, y: 350), color: .systemRed, strokeWidth: 3)
                    DetachedEditorWindowController.open(image: native, annotations: [mark], disableBeautify: true)
                    if let editor = NSApp.windows.first(where: { $0.title.contains("Editor") }) { try snapshot(editor, root.appendingPathComponent("screenshot-editor.png")) }
                }
                let outcome = failures.isEmpty ? "PASS" : "FAIL"
                let detail = failures.isEmpty ? "Real redaction and selected categories passed." : failures.joined(separator: "\n")
                try Data("\(outcome): native shelf, script/workflow workspaces, light/dark snapshots, generated screenshot editor, real OCR, JSON preview, relaunch persistence, edited text-to-script transfer, Keep editing navigation, workflow draft protection, silent copy and explicit shelf opening, compact categorized history and automatic on-device OCR without auto editor passed.\n\(detail)\nNo system clipboard writes, real scripts, uploads or capture permissions used.\n".utf8).write(to: root.appendingPathComponent("result.txt"), options: .atomic)
                NSApp.terminate(nil)
            } catch {
                NSLog("QuickShot probe failed: %@", error.localizedDescription)
                NSApp.terminate(nil)
            }
        }
    }
    private func findButton(_ title: String, in view: NSView) -> NSButton? { if let b = view as? NSButton, b.title == title { return b }; for child in view.subviews { if let b = findButton(title, in: child) { return b } }; return nil }
    private func findTextView(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView { return text }
        for child in view.subviews { if let found = findTextView(in: child) { return found } }; return nil
    }
    private func findField(_ value: String, in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.stringValue == value, field.isEditable { return field }
        for child in view.subviews { if let found = findField(value, in: child) { return found } }; return nil
    }
    private func snapshot(_ window: NSWindow?, _ url: URL) throws {
        guard let view = window?.contentView else { throw QSError.message("Window missing.") }
        view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
        for title in ["Clipboard & actions", "Copy script", "Review & Run", "Save workflow", "Pin / Unpin"] {
            if let button = findButton(title, in: view) {
                let rect = view.convert(button.bounds, from: button)
                guard view.bounds.contains(rect) else { throw QSError.message("\(title) is clipped outside the window.") }
            }
        }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw QSError.message("Cannot snapshot native view.") }
        view.effectiveAppearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
        guard let data = rep.representation(using: .png, properties: [:]) else { throw QSError.message("Cannot encode snapshot.") }; try data.write(to: url)
    }
    private func fixture() throws -> Data {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 900, pixelsHigh: 560, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let context = NSGraphicsContext(bitmapImageRep: rep) else { throw QSError.message("Fixture allocation failed.") }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = context
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 900, height: 560).fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 26), .foregroundColor: NSColor.black]
        for (i, line) in ["Account settings", "Display name: Alex Morgan", "Email: alex@example.com", "Workspace: Personal"].enumerated() { (line as NSString).draw(at: NSPoint(x: 120, y: 440 - i * 80), withAttributes: attributes) }
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]) else { throw QSError.message("Fixture encoding failed.") }; return data
    }
}
#endif
