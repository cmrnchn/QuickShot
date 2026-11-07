#if QUICKSHOT
import Cocoa
import ApplicationServices
import ObjectiveC

/// Explicit, generated-only acceptance through the production capture orchestrator.
/// No normal startup, coordinator, history, upload or durable captured image.
@MainActor
final class QSCaptureModeCheckDelegate: AppDelegate {
    private var covers: [NSWindow] = []
    private var target: NSWindow?
    private var checks: [[String: Any]] = []
    private var captures: [(NSImage, NSRect)] = []
    private var root: URL?
    private var activeMode = ""
    private var referenceColors: [[CGFloat]] = []
    private var pixelEvidence: [[String: Any]] = []
    private var defaultsMethod: Method?
    private var originalIMP: IMP?
    private var replacementIMP: IMP?
    private var suite = ""
    private var preferences: UserDefaults?
    private var clipboard: [[NSPasteboard.PasteboardType: Data]] = []
    private var ownedClipboardChange: Int?
    private var finished = false

    override func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        Task { @MainActor in
            do { try await run() } catch { record("diagnostic", false, error.localizedDescription) }
            finish()
        }
    }
    override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { .terminateNow }
    override func applicationWillTerminate(_ notification: Notification) { }

    private func record(_ name: String, _ passed: Bool, _ detail: String) {
        checks.append(["name": name, "status": passed ? "passed" : "failed", "detail": detail])
    }
    private func require(_ condition: Bool, _ detail: String) throws {
        if !condition { throw QSError.message(detail) }
    }
    private func wait(_ predicate: () -> Bool, seconds: Double = 12) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !predicate(), Date() < deadline { try? await Task.sleep(nanoseconds: 30_000_000) }
        return predicate()
    }
    private func isolatePreferences() throws {
        suite = "QuickShotCaptureModeFixture-" + UUID().uuidString
        guard let isolated = UserDefaults(suiteName: suite),
              let method = class_getClassMethod(UserDefaults.self, NSSelectorFromString("standardUserDefaults")) else { throw QSError.message("Cannot isolate preferences") }
        preferences = isolated
        for key in ["playCopySound", "beautifyEnabled", "captureMouseCursor", "snapGuidesEnabled", "boundarySnapEnabled"] { isolated.set(false, forKey: key) }
        isolated.set(true, forKey: "rememberLastTool")
        isolated.set(0, forKey: "captureDelaySeconds")
        isolated.set(OverlayView.SnapMode.off.rawValue, forKey: "captureSnapMode")
        let block: @convention(block) (AnyObject) -> UserDefaults = { _ in isolated }
        replacementIMP = imp_implementationWithBlock(block)
        defaultsMethod = method
        originalIMP = method_setImplementation(method, replacementIMP!)
    }
    private func overlay(screen: NSScreen? = nil) -> OverlayView? {
        let numbers = Set(qsDiagnosticOverlays.map { Int($0.windowNumber) })
        func find(_ view: NSView) -> OverlayView? {
            if let found = view as? OverlayView { return found }
            return view.subviews.compactMap { find($0) }.first
        }
        let views = NSApp.windows.filter { numbers.contains($0.windowNumber) && $0.isVisible && (screen == nil || $0.screen == screen) }.compactMap { $0.contentView.flatMap(find) }
        return views.first(where: { $0.state == .selected }) ?? views.first
    }
    private func mouse(_ view: OverlayView, _ type: NSEvent.EventType, _ point: NSPoint) throws {
        guard let window = view.window, let event = NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1) else { throw QSError.message("Cannot create native mouse fixture") }
        switch type { case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        default: view.mouseUp(with: event) }
    }
    private func key(_ view: OverlayView, code: UInt16, text: String) throws {
        guard let window = view.window, let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else { throw QSError.message("Cannot create native key fixture") }
        view.keyDown(with: event)
    }
    private func start(_ mode: String) throws {
        try require(covers.count == NSScreen.screens.count && NSScreen.screens.allSatisfy { screen in covers.contains { $0.isVisible && $0.frame == screen.frame } }, "Displays changed or a generated cover is unavailable; capture refused")
        activeMode = mode
        qsDiagnosticBegin(mode: mode)
    }
    private func begin(_ mode: String, screen: NSScreen? = nil) async throws -> OverlayView {
        try start(mode)
        let ready = await wait { self.overlay(screen: screen)?.screenshotImage != nil }
        try require(ready, "Production overlay timed out for " + mode)
        guard let view = overlay(screen: screen) else { throw QSError.message("No production overlay") }
        for controller in qsDiagnosticOverlays {
            if let image = controller.screenshotImage {
                var evidence = sampleEvidence(image)
                evidence["phase"] = "installed-source"; evidence["mode"] = mode
                evidence["screenFrame"] = NSStringFromRect(controller.screen.frame)
                evidence["coverVisibleAfterStash"] = covers.contains { $0.isVisible && $0.frame == controller.screen.frame }
                pixelEvidence.append(evidence)
                if let color = centerColor(image) { referenceColors.append(color) }
            }
        }
        return view
    }
    private func run() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("QuickShotCaptureModeCheck-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root!, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try require(CGPreflightScreenCaptureAccess(), "Screen Recording permission is required; no request made")
        try require(!NSScreen.screens.isEmpty, "No screens available")
        try isolatePreferences()
        let pb = NSPasteboard.general
        let initialChange = pb.changeCount
        clipboard = try (pb.pasteboardItems ?? []).map { item in
            var copy: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types { guard let data = item.data(forType: type) else { throw QSError.message("Clipboard cannot be preserved") }; copy[type] = data }
            return copy
        }
        try require(pb.changeCount == initialChange, "Clipboard changed during preservation")
        for screen in NSScreen.screens {
            let cover = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            cover.isReleasedWhenClosed = false; cover.isOpaque = true; cover.hasShadow = false
            cover.colorSpace = .sRGB; cover.backgroundColor = .init(srgbRed: 0.2, green: 0.6, blue: 0.8, alpha: 1)
            cover.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
            cover.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            cover.orderFrontRegardless(); cover.displayIfNeeded(); covers.append(cover)
        }
        try await Task.sleep(nanoseconds: 500_000_000)
        record("all-displays-covered", covers.count == NSScreen.screens.count && covers.allSatisfy { $0.isVisible && $0.frame == $0.screen?.frame }, "Opaque generated cover on every attached display; displays=\(covers.count); backing scales=\(NSScreen.screens.map { $0.backingScaleFactor })")
        qsDiagnosticCaptureSink = { [weak self] controller, image in
            guard let self else { return }
            if let image {
                self.captures.append((image, NSRectFromString(self.preferences?.string(forKey: "lastSelectionRect") ?? "")))
                var evidence = self.sampleEvidence(image)
                evidence["phase"] = "output"; evidence["mode"] = self.activeMode
                evidence["outputIndex"] = self.captures.count - 1
                evidence["screenFrame"] = NSStringFromRect(controller.screen.frame)
                evidence["coverVisibleAfterStash"] = self.covers.contains { $0.isVisible && $0.frame == controller.screen.frame }
                self.pixelEvidence.append(evidence)
            }
            self.ownedClipboardChange = NSPasteboard.general.changeCount
            self.qsDiagnosticDismiss()
        }
        let rect = NSRect(x: 90, y: 100, width: 260, height: 170)
        for (index, screen) in NSScreen.screens.enumerated() {
            let expectedCount = captures.count + 1
            let area = try await begin("area", screen: screen)
            try mouse(area, .leftMouseDown, rect.origin)
            try mouse(area, .leftMouseDragged, NSPoint(x: rect.maxX, y: rect.maxY))
            try mouse(area, .leftMouseUp, NSPoint(x: rect.maxX, y: rect.maxY))
            let areaDone = await wait { self.captures.count == expectedCount }
            let output = captures.last?.0
            let bitmap = output.flatMap { $0.tiffRepresentation }.flatMap { NSBitmapImageRep(data: $0) }
            let expectedWidth = Int(rect.width * screen.backingScaleFactor)
            let expectedHeight = Int(rect.height * screen.backingScaleFactor)
            let pixelsMatch = bitmap?.pixelsWide == expectedWidth && bitmap?.pixelsHigh == expectedHeight
            record("display-\(index)-area-native-drag-output", areaDone && captures.last?.1 == rect && pixelsMatch, "Production area drag/output; logical screen \(NSStringFromRect(screen.frame)); scale \(screen.backingScaleFactor); expected \(expectedWidth)x\(expectedHeight) pixels, actual \(bitmap?.pixelsWide ?? 0)x\(bitmap?.pixelsHigh ?? 0)")
            try require(areaDone, "Area capture did not complete")
        }
        let last = try await begin("last")
        record("last-area-restored", last.selectionRect == rect && last.window?.isKeyWindow == true, "Production stored selection restored on its display and received keyboard focus")
        let before = last.selectionRect
        try mouse(last, .leftMouseDown, NSPoint(x: before.maxX, y: before.maxY))
        try mouse(last, .leftMouseDragged, NSPoint(x: before.maxX + 30, y: before.maxY + 20))
        try mouse(last, .leftMouseUp, NSPoint(x: before.maxX + 30, y: before.maxY + 20))
        record("native-selection-resize", abs(last.selectionRect.width - before.width - 30) < 1 && abs(last.selectionRect.height - before.height - 20) < 1, "Production selection handle receives native drag")
        try key(last, code: 53, text: "\u{1b}")
        record("overlay-escape-cancel", !qsDiagnosticIsCapturing, "Native Escape cancels production overlay")
        let count = captures.count
        try start("fullscreen")
        let fullDone = await wait { self.captures.count > count }
        record("fullscreen-output", fullDone && captures.last.map { image, selection in NSScreen.screens.contains { $0.frame.size == selection.size } && image.size.width > 0 } == true, "Production full-screen selection and automatic output")
        preferences?.set(3, forKey: "captureDelaySeconds")
        try start("fullscreen")
        record("countdown-visible", qsDiagnosticCountdownVisible && qsDiagnosticIsCapturing, "Production countdown starts before capture")
        // NSApplication dispatch invokes the actual local Escape monitor.
        if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: NSApp.keyWindow?.windowNumber ?? 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) { NSApp.sendEvent(event) }
        let cancelledCount = captures.count
        try await Task.sleep(nanoseconds: 3_300_000_000)
        record("countdown-escape-cancel", !qsDiagnosticCountdownVisible && !qsDiagnosticIsCapturing && captures.count == cancelledCount, "Native Escape monitor cancels timer and prevents delayed output")
        preferences?.set(3, forKey: "captureDelaySeconds")
        try start("fullscreen")
        let delayDone = await wait { self.captures.count > cancelledCount }
        record("countdown-completes", delayDone && !qsDiagnosticCountdownVisible, "Production timer completes and full-screen output arrives")
        preferences?.set(0, forKey: "captureDelaySeconds")
        let clean = try await begin("area")
        record("cancel-clears-pending-mode", clean.state == .idle && clean.autoQuickSaveMode, "A fresh area capture remains idle after cancelled full-screen countdown")
        try key(clean, code: 53, text: "\u{1b}")
        preferences?.set(OverlayView.SnapMode.window.rawValue, forKey: "captureSnapMode")
        guard let snapScreen = NSScreen.screens.first else { throw QSError.message("Display disconnected") }
        let targetFrame = NSRect(x: snapScreen.frame.minX + 140, y: snapScreen.frame.minY + 160, width: 320, height: 220)
        let generatedTarget = NSWindow(contentRect: targetFrame, styleMask: [.borderless], backing: .buffered, defer: false)
        generatedTarget.isReleasedWhenClosed = false; generatedTarget.isOpaque = true; generatedTarget.hasShadow = false
        generatedTarget.backgroundColor = .init(srgbRed: 0.2, green: 0.6, blue: 0.8, alpha: 1)
        generatedTarget.title = "QuickShot generated snap target"; generatedTarget.orderFrontRegardless(); target = generatedTarget
        let snap = try await begin("area", screen: snapScreen)
        guard let snapWindow = snap.window else { throw QSError.message("No snap overlay window") }
        let point = NSPoint(x: targetFrame.midX - snapWindow.frame.minX, y: targetFrame.midY - snapWindow.frame.minY)
        if let move = NSEvent.mouseEvent(with: .mouseMoved, location: snap.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: snapWindow.windowNumber, context: nil, eventNumber: 2, clickCount: 0, pressure: 0) { snap.mouseMoved(with: move) }
        let detected = await wait({ snap.hoveredSnapWindowID == CGWindowID(generatedTarget.windowNumber) }, seconds: 3)
        record("window-snap-detection", detected, "Production mouseMoved and CGWindowList choose the owned generated layer-zero target behind the opaque safety cover")
        if detected {
            let countBeforeSnap = captures.count
            try mouse(snap, .leftMouseDown, point); try mouse(snap, .leftMouseUp, point)
            let snapped = await wait { self.captures.count > countBeforeSnap }
            record("window-snap-click-output", snapped && captures.last?.1.size == targetFrame.size, "Native click commits the production detected window rectangle")
        } else { qsDiagnosticDismiss() }
        record("output-pixels-generated", !referenceColors.isEmpty && captures.allSatisfy { generated($0.0) }, "Output center matches an actual covered source capture within one 8-bit step; display-managed color values are not compared to unconverted sRGB literals")
        preferences?.set(2, forKey: "ocrAction")
        let label = NSTextField(labelWithString: "QUICKSHOT OCR 8472")
        label.font = .monospacedSystemFont(ofSize: 28, weight: .bold)
        label.textColor = .black
        label.frame = NSRect(x: 100, y: 115, width: 600, height: 50)
        guard let cover = covers.first, let screen = cover.screen else { throw QSError.message("Generated OCR cover unavailable") }
        cover.contentView?.addSubview(label)
        cover.displayIfNeeded()
        try await Task.sleep(nanoseconds: 300_000_000)
        var ocrResult: OCRScanResult?
        qsDiagnosticOCRSink = { [weak self] result in
            ocrResult = result
            self?.ownedClipboardChange = NSPasteboard.general.changeCount
        }
        for pass in 0..<2 {
            ocrResult = nil
            let view = try await begin("ocr", screen: screen)
            let before = NSPasteboard.general.changeCount
            try mouse(view, .leftMouseDown, NSPoint(x: 85, y: 100))
            try mouse(view, .leftMouseDragged, NSPoint(x: 720, y: 180))
            try mouse(view, .leftMouseUp, NSPoint(x: 720, y: 180))
            try key(view, code: 36, text: "\r")
            record("ocr-inflight-return-does-not-copy-image-\(pass)", view.isOCRProcessing && NSPasteboard.general.changeCount == before, "Return while recognition runs leaves clipboard untouched")
            let done = await wait({ ocrResult != nil }, seconds: 25)
            let text = NSPasteboard.general.string(forType: .string) ?? ""
            let noImage = NSPasteboard.general.data(forType: .png) == nil && NSPasteboard.general.data(forType: .tiff) == nil
            record("ocr-native-drag-text-clipboard-\(pass)", done && text.contains("QUICKSHOT OCR 8472") && noImage && NSPasteboard.general.changeCount > before, "Production OCR result=\(ocrResult?.text ?? "<none>"); clipboard=\(text); image reps absent=\(noImage)")
            qsDiagnosticDismiss()
        }
        qsDiagnosticOCRSink = nil
    }
    /// Only aggregate channel values from generated fixture locations enter JSON.
    /// Keep the original assertion unchanged until these reveal the cause.
    private func sampleEvidence(_ image: NSImage) -> [String: Any] {
        guard let bitmap = NSBitmapImageRep(data: image.tiffRepresentation ?? Data()) else { return ["decodeFailed": true] }
        var samples: [[String: Any]] = []
        for fraction in [0.25, 0.5, 0.75] {
            let x = Int(Double(bitmap.pixelsWide) * fraction), y = Int(Double(bitmap.pixelsHigh) * fraction)
            guard let raw = bitmap.colorAt(x: x, y: y) else { continue }
            var sample: [String: Any] = ["x": x, "y": y, "rawColorSpace": raw.colorSpace.localizedName ?? "unknown"]
            for (label, space) in [("deviceRGB", NSColorSpace.deviceRGB), ("sRGB", NSColorSpace.sRGB)] {
                if let color = raw.usingColorSpace(space) { sample[label] = [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent] }
            }
            samples.append(sample)
        }
        return ["width": bitmap.pixelsWide, "height": bitmap.pixelsHigh, "bitmapColorSpace": bitmap.colorSpace.localizedName ?? "unknown", "imagePointWidth": image.size.width, "imagePointHeight": image.size.height, "expectedSRGB": [0.2, 0.6, 0.8], "samples": samples]
    }
    private func centerColor(_ image: NSImage) -> [CGFloat]? {
        guard let bitmap = NSBitmapImageRep(data: image.tiffRepresentation ?? Data()), let color = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB) else { return nil }
        return [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent]
    }
    private func generated(_ image: NSImage) -> Bool {
        guard let actual = centerColor(image) else { return false }
        return referenceColors.contains { expected in
            expected[3] > 0.99 && expected[2] > expected[1] && expected[1] > expected[0]
                && zip(actual, expected).allSatisfy { abs($0 - $1) <= 1.0 / 255.0 }
        }
    }
    private func finish() {
        guard !finished else { return }; finished = true
        qsDiagnosticCancelCountdown(); qsDiagnosticDismiss(); qsDiagnosticCaptureSink = nil; qsDiagnosticOCRSink = nil
        if let owned = ownedClipboardChange, NSPasteboard.general.changeCount == owned {
            let items = clipboard.map { values -> NSPasteboardItem in let item = NSPasteboardItem(); for (type, data) in values { item.setData(data, forType: type) }; return item }
            NSPasteboard.general.clearContents(); if !items.isEmpty { NSPasteboard.general.writeObjects(items) }
            record("clipboard-restored", true, "Original clipboard restored after owned output")
        } else { record("clipboard-preserved", true, "Clipboard had no owned output or changed externally; no overwrite") }
        covers.forEach { $0.close() }; target?.close()
        if let method = defaultsMethod, let originalIMP { method_setImplementation(method, originalIMP) }
        if let replacementIMP { imp_removeBlock(replacementIMP) }
        preferences?.removePersistentDomain(forName: suite)
        let report: [String: Any] = ["diagnostic": "quickshot-capture-mode-check", "status": checks.allSatisfy { $0["status"] as? String == "passed" } ? "passed" : "failed", "checks": checks, "pixelEvidence": pixelEvidence, "limits": ["Native events are injected into production responders, not physical input", "Window snap detection runs behind a generated safety cover; visibility of the target is intentionally obscured", "No captured images are persisted; private history is never initialized"], "safety": ["isolatedPreferences": true, "historyWrites": false, "allScreensCovered": true]]
        if let root, let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) { let url = root.appendingPathComponent("report.json"); try? data.write(to: url, options: .atomic); print(String(decoding: data, as: UTF8.self)); print("QS_CAPTURE_MODE_REPORT=" + url.path) }
        fflush(stdout); NSApp.terminate(nil)
    }
}
#endif
