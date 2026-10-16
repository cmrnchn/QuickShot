#if QUICKSHOT
import Cocoa

/// Opt-in in-process UI probe. Uses generated images, an isolated pasteboard and
/// an explicit output folder; never starts the clipboard monitor or real effects.
@MainActor
final class QSProbeDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: QSCoordinator?
    private var controller: QSWindowController?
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
                let w = QSWindowController(coordinator: c); controller = w; w.showWindow(nil); w.window?.makeKeyAndOrderFront(nil)
                for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                    w.window?.appearance = NSAppearance(named: appearance)
                    c.select(png); w.renderSelection(); try snapshot(w.window, root.appendingPathComponent("shelf-\(appearance.rawValue).png"))
                    c.select(script); w.renderSelection(); try snapshot(w.window, root.appendingPathComponent("script-\(appearance.rawValue).png"))
                    w.showWorkflows(); try snapshot(w.window, root.appendingPathComponent("workflow-\(appearance.rawValue).png"))
                    // Return through the real navigation action rather than a test-only reset API.
                    if let view = w.window?.contentView { findButton("Clipboard & actions", in: view)?.performClick(nil) }
                }
                let redacted = try await Task.detached { try QSTransforms.redact(image) }.value
                let recognized = try await Task.detached { try QSTransforms.recognize(redacted) }.value
                guard !recognized.contains("alex@example.com") else { throw QSError.message("Redacted text leaked into OCR.") }
                let preview = try await QSWorkflowExecutor.preview(QSWorkflow.presets[2], item: json)
                guard preview.text?.contains("history") == true else { throw QSError.message("JSON preview failed.") }
                let restored = try await QSClipboardStore(directory: root.appendingPathComponent("store/Clipboard")).load()
                guard restored.count == 4 else { throw QSError.message("Relaunch persistence failed.") }
                if let native = NSImage(data: image) {
                    let mark = Annotation(tool: .rectangle, startPoint: NSPoint(x: 200, y: 100), endPoint: NSPoint(x: 600, y: 350), color: .systemRed, strokeWidth: 3)
                    DetachedEditorWindowController.open(image: native, annotations: [mark], disableBeautify: true)
                    if let editor = NSApp.windows.first(where: { $0.title.contains("Editor") }) { try snapshot(editor, root.appendingPathComponent("screenshot-editor.png")) }
                }
                try Data("PASS: native shelf, script/workflow workspaces, light/dark snapshots, generated screenshot editor, real OCR/redaction, JSON preview, relaunch persistence. No system clipboard writes, real scripts, uploads or capture permissions used.\n".utf8).write(to: root.appendingPathComponent("result.txt"), options: .atomic)
                NSApp.terminate(nil)
            } catch {
                NSLog("QuickShot probe failed: %@", error.localizedDescription)
                NSApp.terminate(nil)
            }
        }
    }
    private func findButton(_ title: String, in view: NSView) -> NSButton? { if let b = view as? NSButton, b.title == title { return b }; for child in view.subviews { if let b = findButton(title, in: child) { return b } }; return nil }
    private func snapshot(_ window: NSWindow?, _ url: URL) throws {
        guard let view = window?.contentView else { throw QSError.message("Window missing.") }
        view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
        if let navigation = findButton("Clipboard & actions", in: view) {
            let rect = view.convert(navigation.bounds, from: navigation)
            guard view.bounds.contains(rect) else { throw QSError.message("Navigation is clipped outside the window.") }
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
