#if QUICKSHOT
import Cocoa
import ApplicationServices
import ObjectiveC

/// Generated-only native input acceptance; launched explicitly, never by app startup.
@MainActor
final class QSInteractionCheckDelegate: NSObject, NSApplicationDelegate {
    private var fixtureWindow: NSWindow?
    private var scrollController: ScrollCaptureController?
    private var checks: [[String: Any]] = []
    private var isolatedDefaults: UserDefaults?
    private var defaultsMethod: Method?
    private var originalDefaultsIMP: IMP?
    private var replacementDefaultsIMP: IMP?
    private var defaultsSuite = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        Task { @MainActor in
            do { try await self.run() }
            catch { self.record("diagnostic", false, "\(error)") }
            self.scrollController?.cancelSession()
            self.fixtureWindow?.close()
            self.restoreDefaults()
            NSApp.terminate(nil)
        }
    }
    private func record(_ name: String, _ passed: Bool, _ detail: String) {
        checks.append(["name": name, "status": passed ? "passed" : "failed", "detail": detail])
    }
    private func isolateDefaults() throws {
        defaultsSuite = "QuickShotInteractionFixture-" + UUID().uuidString
        guard let isolated = UserDefaults(suiteName: defaultsSuite),
              let method = class_getClassMethod(UserDefaults.self, NSSelectorFromString("standardUserDefaults")) else {
            throw NSError(domain: "QuickShotInteraction", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot isolate native tool preference writes"])
        }
        isolatedDefaults = isolated
        isolated.set(false, forKey: "rememberLastTool")
        // The exact movement assertion below intentionally measures raw drag
        // displacement; default alignment snapping can add a few pixels.
        isolated.set(false, forKey: "snapGuidesEnabled")
        let block: @convention(block) (AnyObject) -> UserDefaults = { _ in isolated }
        let replacement = imp_implementationWithBlock(block)
        defaultsMethod = method; replacementDefaultsIMP = replacement
        originalDefaultsIMP = method_setImplementation(method, replacement)
    }
    private func restoreDefaults() {
        if let method = defaultsMethod, let old = originalDefaultsIMP { method_setImplementation(method, old) }
        if let replacement = replacementDefaultsIMP { imp_removeBlock(replacement) }
        isolatedDefaults?.removePersistentDomain(forName: defaultsSuite)
        defaultsMethod = nil; originalDefaultsIMP = nil; replacementDefaultsIMP = nil; isolatedDefaults = nil
    }
    private func run() async throws {
        try isolateDefaults()
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("QuickShotInteractionCheck-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let window = NSWindow(contentRect: NSRect(x: 160, y: 180, width: 640, height: 480), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.title = "QuickShot generated interaction fixture"
        fixtureWindow = window
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        window.contentView = host
        let editor = EditorView(frame: NSRect(x: 80, y: 90, width: 400, height: 300))
        host.addSubview(editor)
        editor.screenshotImage = imageFixture()
        editor.applySelection(NSRect(x: 0, y: 0, width: 400, height: 300))
        editor.showToolbars = false
        window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        window.makeFirstResponder(editor)
        // Direct native methods still run production coordinate conversion,
        // tool dispatch, selection manipulation and image-transform undo.
        func mouse(_ type: NSEvent.EventType, _ point: NSPoint, modifiers: NSEvent.ModifierFlags = []) {
            let location = editor.convert(point, to: nil)
            guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1) else { return }
            switch type { case .leftMouseDown: editor.mouseDown(with: event)
            case .leftMouseDragged: editor.mouseDragged(with: event)
            default: editor.mouseUp(with: event) }
        }
        editor.currentTool = .filledRectangle
        mouse(.leftMouseDown, NSPoint(x: 80, y: 90)); mouse(.leftMouseDragged, NSPoint(x: 170, y: 160)); mouse(.leftMouseUp, NSPoint(x: 170, y: 160))
        record("native-rectangle-create", editor.annotations.count == 1, "Native down/drag/up creates annotation through production handler")
        if let annotation = editor.annotations.first {
            let start = annotation.startPoint
            editor.currentTool = .select
            mouse(.leftMouseDown, NSPoint(x: 125, y: 125)); mouse(.leftMouseDragged, NSPoint(x: 155, y: 145)); mouse(.leftMouseUp, NSPoint(x: 155, y: 145))
            let movedStart = annotation.startPoint
            let moved = abs(movedStart.x - start.x - 30) < 1 && abs(movedStart.y - start.y - 20) < 1
            record("native-select-move", moved, "Snapping disabled in isolated fixture. Before \(NSStringFromPoint(start)), after \(NSStringFromPoint(movedStart)), observed delta \(movedStart.x - start.x)x\(movedStart.y - start.y), expected 30x20 canvas points")
            editor.undo()
            record("native-move-undo", moved && editor.annotations.contains(where: { $0 === annotation }) && abs(annotation.startPoint.x - start.x) < 1 && abs(annotation.startPoint.y - start.y) < 1, "Production undo retains original annotation and restores coordinates: \(NSStringFromPoint(annotation.startPoint)); before movement \(NSStringFromPoint(start))")
        } else { record("native-select-move", false, "Prerequisite annotation missing") }
        editor.annotations = []
        editor.currentTool = .colorSampler
        mouse(.leftMouseDown, NSPoint(x: 300, y: 220)); mouse(.leftMouseUp, NSPoint(x: 300, y: 220))
        let sampled = editor.currentColor.usingColorSpace(.sRGB)
        record("native-color-sampler", sampled.map { $0.greenComponent > 0.9 && $0.redComponent < 0.1 && $0.blueComponent < 0.1 } ?? false, "Left click samples known green generated pixels; no clipboard action")
        editor.currentTool = .crop
        mouse(.leftMouseDown, NSPoint(x: 60, y: 50)); mouse(.leftMouseDragged, NSPoint(x: 260, y: 200)); mouse(.leftMouseUp, NSPoint(x: 260, y: 200))
        let cropped = editor.compositedImage()?.size
        record("native-crop", cropped == NSSize(width: 200, height: 150), "Native crop events flatten generated image to 200x150 points")
        editor.undo()
        record("native-crop-undo", editor.compositedImage()?.size == NSSize(width: 400, height: 300), "Production image-transform undo restores 400x300 fixture")
        // Each gesture uses an empty document and clean undo history. Assertions
        // cover public behavior: commit exactly once, visible extent, and history.
        let gestureTools: [AnnotationTool] = [.pencil, .line, .arrow, .rectangle,
            .filledRectangle, .ellipse, .marker, .number, .stamp, .pixelate,
            .blur, .loupe, .measure, .highlight]
        for tool in gestureTools {
            editor.annotations = []; editor.undoStack = []; editor.redoStack = []
            // Blur remains a persisted legacy enum; the toolbar's Censor mode
            // now creates pixelate annotations with .blur as their censorMode.
            let gestureTool: AnnotationTool = tool == .blur ? .pixelate : tool
            isolatedDefaults?.set((tool == .blur ? CensorMode.blur : CensorMode.pixelate).rawValue, forKey: "censorMode")
            editor.currentTool = gestureTool
            mouse(.leftMouseDown, NSPoint(x: 70, y: 70))
            mouse(.leftMouseDragged, NSPoint(x: 110, y: 100))
            mouse(.leftMouseDragged, NSPoint(x: 180, y: 150))
            mouse(.leftMouseUp, NSPoint(x: 180, y: 150))
            let created = editor.annotations.count == 1 && editor.annotations.first?.tool == gestureTool
                && (tool != .blur || editor.annotations.first?.censorMode == .blur)
            let annotation = editor.annotations.first
            let extent = annotation?.boundingRect ?? .zero
            let visible = extent.width > 0 && extent.height > 0 && editor.compositedImage() != nil
            record("native-tool-\(tool)-commit", created && visible,
                   "Generated native down/drag/drag/up: count \(editor.annotations.count), bounds \(NSStringFromRect(extent)), undo entries \(editor.undoStack.count)")
            editor.undo()
            let removed = editor.annotations.isEmpty
            editor.redo()
            let restored = editor.annotations.count == 1 && editor.annotations.first === annotation
            record("native-tool-\(tool)-history", created && removed && restored,
                   "Undo removes committed annotation; redo restores same annotation identity. Removed \(removed), restored \(restored)")
        }
        editor.annotations = []; editor.undoStack = []; editor.redoStack = []
        editor.currentTool = .text
        mouse(.leftMouseDown, NSPoint(x: 80, y: 180)); mouse(.leftMouseUp, NSPoint(x: 80, y: 180))
        let beganText = editor.textEditView != nil
        editor.textEditView?.insertText("Generated rich text", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.textEditView?.setSelectedRange(NSRange(location: 0, length: 9))
        editor.textEditor.toggleBold()
        editor.commitTextFieldIfNeeded()
        let text = editor.annotations.first
        let font = text?.attributedText?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        let boldPreserved = font.map { NSFontManager.shared.traits(of: $0).contains(.boldFontMask) } ?? false
        record("native-rich-text-commit", beganText && editor.textEditView == nil && text?.text == "Generated rich text" && boldPreserved && text?.textImage != nil,
               "Native text placement, NSTextView insertion, selection formatting, production commit; began \(beganText), bold preserved \(boldPreserved), annotation count \(editor.annotations.count)")
        editor.undo(); let textRemoved = editor.annotations.isEmpty; editor.redo()
        record("native-rich-text-history", textRemoved && editor.annotations.first === text,
               "Text commit undo removes annotation and redo restores it")
        editor.annotations = []; editor.undoStack = []; editor.redoStack = []
        mouse(.leftMouseDown, NSPoint(x: 80, y: 180)); mouse(.leftMouseUp, NSPoint(x: 80, y: 180))
        editor.textEditView?.insertText("Cancelled generated text", replacementRange: NSRange(location: NSNotFound, length: 0))
        let cancelBegan = editor.textEditView != nil
        editor.textEditor.cancel(canvas: editor)
        record("native-text-cancel", cancelBegan && editor.textEditView == nil && editor.annotations.isEmpty && editor.undoStack.isEmpty,
               "Cancelling newly inserted text removes native text view without annotation or undo entry")
        // A real selected shape exposes native resize handles and Delete routing.
        editor.currentTool = .filledRectangle
        mouse(.leftMouseDown, NSPoint(x: 80, y: 70)); mouse(.leftMouseDragged, NSPoint(x: 180, y: 150)); mouse(.leftMouseUp, NSPoint(x: 180, y: 150))
        editor.currentTool = .select
        mouse(.leftMouseDown, NSPoint(x: 130, y: 110)); mouse(.leftMouseUp, NSPoint(x: 130, y: 110))
        if let shape = editor.annotations.first {
            let before = shape.boundingRect
            // Controls are produced by the normal drawing pass, as they are
            // before a human can click the visible handle. Flush that pass.
            editor.needsDisplay = true
            window.displayIfNeeded()
            editor.displayIfNeeded()
            let handle = NSPoint(x: before.maxX + shape.strokeWidth / 2 + 4,
                                 y: before.maxY + shape.strokeWidth / 2 + 4)
            mouse(.leftMouseDown, handle)
            mouse(.leftMouseDragged, NSPoint(x: handle.x + 35, y: handle.y + 25))
            mouse(.leftMouseUp, NSPoint(x: handle.x + 35, y: handle.y + 25))
            let after = shape.boundingRect
            let resized = after.width > before.width + 20 && after.height > before.height + 10
            record("native-selection-resize", resized, "Before \(NSStringFromRect(before)), visible handle \(NSStringFromPoint(handle)), after \(NSStringFromRect(after))")
            editor.undo()
            record("native-selection-resize-undo", resized && shape.boundingRect == before, "Resize undo restores original bounds \(NSStringFromRect(shape.boundingRect))")
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51) {
                editor.keyDown(with: event)
            }
            let deleted = editor.annotations.isEmpty
            editor.undo()
            record("native-selection-delete-undo", deleted && editor.annotations.first === shape,
                   "Native Delete removes selected annotation; undo restores original identity. Deleted \(deleted)")
        } else { record("native-selection-resize", false, "No shape created") }
        editor.annotations = []; editor.undoStack = []; editor.redoStack = []
        checks.append(["name": "native-multiselect", "status": "untested", "detail": "Production multi-selection reads physical Control modifier state; direct generated NSEvents cannot establish that state. No global modifier events posted."])
        editor.screenshotImage = imageFixture()
        func imagePixel(at point: NSPoint) -> String? {
            guard let cg = editor.screenshotImage?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let color = NSBitmapImageRep(cgImage: cg).colorAt(x: Int(point.x), y: cg.height - 1 - Int(point.y))?.usingColorSpace(.sRGB) else { return nil }
            return String(format: "%02X%02X%02X", Int((color.redComponent * 255).rounded()), Int((color.greenComponent * 255).rounded()), Int((color.blueComponent * 255).rounded()))
        }
        let originalLeft = imagePixel(at: NSPoint(x: 40, y: 40))
        let originalRight = imagePixel(at: NSPoint(x: 360, y: 40))
        editor.flipImageHorizontally()
        let flippedLeft = imagePixel(at: NSPoint(x: 40, y: 40))
        editor.undo()
        let restoredLeft = imagePixel(at: NSPoint(x: 40, y: 40))
        record("native-horizontal-flip-undo", originalLeft != originalRight && flippedLeft == originalRight && restoredLeft == originalLeft,
               "Generated asymmetric image pixel samples: left \(originalLeft ?? "nil"), right \(originalRight ?? "nil"), flipped left \(flippedLeft ?? "nil"), undo left \(restoredLeft ?? "nil")")
        let originalBottom = imagePixel(at: NSPoint(x: 40, y: 40))
        let originalTop = imagePixel(at: NSPoint(x: 40, y: 260))
        editor.flipImageVertically()
        let flippedBottom = imagePixel(at: NSPoint(x: 40, y: 40))
        editor.undo()
        record("native-vertical-flip-undo", originalBottom != originalTop && flippedBottom == originalTop && imagePixel(at: NSPoint(x: 40, y: 40)) == originalBottom,
               "Vertical flip exchanges asymmetric generated pixel regions and undo restores source")
        checks.append(["name": "native-translate-overlay", "status": "untested", "detail": "Translation is an async OCR/service action, not a drawing gesture; isolated service fixtures cover it separately"])
        try checkHistory(in: output)
        // Scroll capture is screen-region based. Do not invoke unless the user
        // opted into it explicitly; normal interaction check stays isolated.
        if ProcessInfo.processInfo.arguments.contains("--include-scroll-fixture") {
            await scrollFixture(window: window)
        } else {
            checks.append(["name": "production-scroll-stitch", "status": "untested", "detail": "Requires --include-scroll-fixture and existing Screen Recording/Accessibility grants; posts global scroll only while own generated window is frontmost"])
        }
        let report: [String: Any] = ["diagnostic": "quickshot-interaction-check", "status": checks.contains { $0["status"] as? String == "failed" } ? "failed" : "passed-with-explicit-gaps", "results": checks, "limits": ["Direct AppKit events exercise own view; physical keyboard/global shortcuts remain separate", "Scroll stitch coverage when opted in establishes growing output only; no exhaustive omission/duplication guarantee"], "safety": ["generalPasteboardAccess": false, "historyAccess": false, "network": false, "personalPreferenceWrites": false]]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("report.json"))
        print("QUICKSHOT_INTERACTION_CHECK_REPORT \(output.appendingPathComponent("report.json").path)")
    }
    private func checkHistory(in output: URL) throws {
        let board = NSPasteboard(name: .init("QuickShotHistoryFixture-" + UUID().uuidString))
        defer { board.releaseGlobally() }
        let coordinator = QSCoordinator(directory: output.appendingPathComponent("isolated-history"), pasteboard: board)
        let history = QSHistoryShelfController(coordinator: coordinator)
        defer { history.close() }
        history.present()
        guard let window = history.window,
              let shelf = window.initialFirstResponder as? QSClipboardShelfView else {
            record("history-window", false, "Production history did not mount its shelf.")
            return
        }
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(descendants)
        }
        func snapshot(_ name: String) throws {
            guard let root = window.contentView,
                  let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) else {
                throw QSError.message("History could not render into a bitmap.")
            }
            root.cacheDisplay(in: root.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else {
                throw QSError.message("History snapshot could not be encoded.")
            }
            try png.write(to: output.appendingPathComponent(name + ".png"))
        }
        let searchable = descendants(shelf).contains { $0 is NSSearchField && !$0.isHidden && $0.frame.width > 0 }
        let emptyNote = descendants(shelf).compactMap { $0 as? NSTextField }.contains {
            $0.stringValue == "Copies and captures show up here." && $0.frame.height > 0
        }
        record("history-empty", window.isVisible && window.alphaValue == 1 && searchable && emptyNote,
               "Production history shows search and the empty-state message.")
        try snapshot("history-empty")
        coordinator.items = try (1...60).map { try QSClipboardItem(text: "Generated clipboard card \($0)") }
        coordinator.selected = coordinator.items.first
        coordinator.refresh()
        window.contentView?.layoutSubtreeIfNeeded()
        let views = descendants(shelf)
        let visibleCards = views.compactMap { $0 as? QSClipboardCardView }.filter { $0.visibleRect.height > 0 }
        let verticalScroll = views.compactMap { $0 as? NSScrollView }.contains {
            $0.hasVerticalScroller && ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height
        }
        record("history-populated", !visibleCards.isEmpty && verticalScroll,
               "Production history shows generated cards and a scrollable vertical grid.")
        try snapshot("history-populated")
        if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                       timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                       characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8) {
            window.sendEvent(event)
        }
        record("history-keyboard-copy", board.string(forType: .string) == coordinator.items.first?.text,
               "AppKit routes Cmd+C on a focused history card to a private pasteboard.")
    }

    private func imageFixture() -> NSImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 300, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 1600, bitsPerPixel: 32)!
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.green.setFill(); NSRect(x: 0, y: 0, width: 400, height: 300).fill()
        NSColor.blue.setFill(); NSRect(x: 0, y: 0, width: 180, height: 180).fill()
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: 400, height: 300)); image.addRepresentation(rep); return image
    }
    private func scrollFixture(window: NSWindow) async {
        guard CGPreflightScreenCaptureAccess(), AXIsProcessTrusted(), let screen = window.screen else {
            checks.append(["name": "production-scroll-stitch", "status": "blocked", "detail": "Existing Screen Recording and Accessibility grants required; no request made"]); return
        }
        window.setContentSize(NSSize(width: 640, height: 480))
        let scroll = InteractionScrollFixtureView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = false; scroll.drawsBackground = true
        scroll.documentView = ScrollFixtureView(frame: NSRect(x: 0, y: 0, width: 640, height: 1600))
        window.contentView = scroll; window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        // Explicitly place the flipped document at its top. NSView.scroll(_ :)
        // merely scrolls a point into view and does not promise the clip origin.
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        window.makeFirstResponder(scroll)
        window.displayIfNeeded()
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // LaunchServices may still be completing the application's activation.
        // Yield while activation settles, leaving a bounded opportunity for an
        // explicit user/UI raise. Never scroll before both ownership checks pass.
        let activationDeadline = Date().addingTimeInterval(8)
        while Date() < activationDeadline {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == ownPID && NSApp.keyWindow === window { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == ownPID, NSApp.keyWindow === window else {
            checks.append(["name": "production-scroll-stitch", "status": "blocked", "detail": "Generated window activation did not settle within 8 seconds", "ownPID": ownPID, "frontmostPID": NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1, "appActive": NSApp.isActive, "fixtureKey": NSApp.keyWindow === window, "fixtureVisible": window.isVisible]); return
        }
        // Keep the capture region inset inside the generated window. The
        // production API captures a screen region, hence the foreground guard.
        let rect = window.convertToScreen(scroll.contentView.convert(scroll.contentView.bounds.insetBy(dx: 20, dy: 20), to: nil))
        let contentRect = window.convertToScreen(scroll.convert(scroll.bounds, to: nil))
        guard contentRect.contains(rect), screen.frame.contains(rect) else {
            checks.append(["name": "production-scroll-stitch", "status": "blocked", "detail": "Fixture capture rectangle is outside its generated window or screen"]); return
        }
        isolatedDefaults?.set(true, forKey: "scrollAutoScrollEnabled")
        isolatedDefaults?.set(2, forKey: "scrollAutoScrollSpeed")
        isolatedDefaults?.set(1500, forKey: "scrollMaxHeight")
        let initialOrigin = scroll.contentView.bounds.origin
        let controller = ScrollCaptureController(captureRect: rect, screen: screen)
        scrollController = controller
        var done = false; var result: NSImage?; var interrupted = false; var timedOut = false
        controller.onSessionDone = { image in result = image; done = true }
        let deadline = Date().addingTimeInterval(12)
        let watchdog = Task { @MainActor in
            while !done && !Task.isCancelled {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier != ownPID || NSApp.keyWindow !== window || !window.isVisible || window.isMiniaturized {
                    interrupted = true; controller.cancelSession(); done = true; break
                }
                if Date() >= deadline { timedOut = true; controller.stopSession(); done = true; break }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
        await controller.startSession()
        while !done { try? await Task.sleep(nanoseconds: 50_000_000) }
        watchdog.cancel(); controller.cancelSession(); scrollController = nil
        let finalOrigin = scroll.contentView.bounds.origin
        let scrollDetails = "Initial clip origin \(NSStringFromPoint(initialOrigin)); final \(NSStringFromPoint(finalOrigin)); native wheel events \(scroll.wheelEventCount), accumulated scrollingDeltaY \(scroll.accumulatedDeltaY); documentVisibleRect \(NSStringFromRect(scroll.documentVisibleRect)); production strips \(controller.stripCount), stitchedPixelSize \(NSStringFromSize(controller.stitchedPixelSize)), frozenTopHeight \(controller.frozenTopHeight)"
        if interrupted {
            checks.append(["name": "production-scroll-stitch", "status": "blocked", "detail": "User changed foreground window; diagnostic cancelled. " + scrollDetails])
        } else {
            record("production-scroll-stitch", !timedOut && (result?.size.height ?? 0) > rect.height + 30 && controller.stripCount > 1, "Production session yielded \(controller.stripCount) strips, output height \(result?.size.height ?? 0), viewport \(rect.height); exhaustive row integrity untested. " + scrollDetails)
        }

        guard !interrupted,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == ownPID,
              NSApp.keyWindow === window else { return }
        isolatedDefaults?.set(false, forKey: "scrollAutoScrollEnabled")
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        window.displayIfNeeded()
        let manual = ScrollCaptureController(captureRect: rect, screen: screen)
        scrollController = manual
        var stopped = false
        var manualResult: NSImage?
        manual.onSessionDone = { image in manualResult = image; stopped = true }
        await manual.startSession()
        let finalScroll: CGFloat = 110
        scroll.contentView.scroll(to: NSPoint(x: 0, y: finalScroll))
        scroll.reflectScrolledClipView(scroll.contentView)
        window.displayIfNeeded()
        manual.requestStop()
        let stopDeadline = Date().addingTimeInterval(4)
        while !stopped && Date() < stopDeadline {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier != ownPID || NSApp.keyWindow !== window {
                manual.cancelSession()
                checks.append(["name": "production-scroll-final-viewport", "status": "blocked", "detail": "Generated fixture lost focus."])
                return
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        let expectedHeight = CGFloat(manual.viewportPixelHeight) / screen.backingScaleFactor + finalScroll
        let actualHeight = manualResult?.size.height ?? 0
        record("production-scroll-final-viewport", stopped && abs(actualHeight - expectedHeight) <= 2 && manual.completionWarning == nil,
               "Stopped immediately after scrolling the generated viewport 110 points. Expected \(expectedHeight), got \(actualHeight).")
        manual.cancelSession()
        scrollController = nil

    }
}
@MainActor
private final class InteractionScrollFixtureView: NSScrollView {
    var wheelEventCount = 0
    var accumulatedDeltaY: CGFloat = 0
    override var acceptsFirstResponder: Bool { true }
    override func scrollWheel(with event: NSEvent) {
        wheelEventCount += 1
        accumulatedDeltaY += event.scrollingDeltaY
        super.scrollWheel(with: event)
    }
}
@MainActor
private final class ScrollFixtureView: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        for row in 0..<40 {
            let y = CGFloat(row * 40)
            NSColor(calibratedHue: CGFloat(row) / 40, saturation: 0.7, brightness: row % 2 == 0 ? 0.9 : 0.65, alpha: 1).setFill()
            NSRect(x: 0, y: y, width: bounds.width, height: 40).fill()
            "Generated row \(row) — \(row * 137)".draw(at: NSPoint(x: 30, y: y + 10), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 18, weight: .medium), .foregroundColor: NSColor.black])
        }
    }
}
#endif
