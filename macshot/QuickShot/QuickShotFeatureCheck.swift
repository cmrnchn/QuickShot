#if QUICKSHOT
import Cocoa
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Opt-in generated-fixture acceptance. Uses no screen capture, general
/// pasteboard, history, network, permission requests, or persistent preferences.
@MainActor
final class QSFeatureCheckDelegate: NSObject, NSApplicationDelegate, PinWindowControllerDelegate {
    private var pinClosed = false
    func pinWindowDidClose(_ controller: PinWindowController) { pinClosed = true }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        do { try run() }
        catch { print("QUICKSHOT_FEATURE_CHECK_ERROR \(error)") }
        NSApp.terminate(nil)
    }

    private func run() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("QuickShotFeatureCheck-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let source = fixture()
        var results: [[String: Any]] = []
        func record(_ name: String, _ passed: Bool, _ detail: String) {
            results.append(["name": name, "status": passed ? "passed" : "failed", "detail": detail])
        }
        // Argument-domain overrides are process-local. Restore even on failure.
        let defaults = UserDefaults.standard
        let oldArguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(oldArguments, forName: UserDefaults.argumentDomain) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        for format in ImageEncoder.Format.allCases where ImageEncoder.isFormatAvailable(format) {
            var arguments = oldArguments
            arguments["imageFormat"] = format.rawValue
            arguments["downscaleRetina"] = false
            defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
            let prepared = try ImageEncoder.PreparedImage(source)
            let data = prepared.encode()
            let decoded = data.flatMap { NSImage(data: $0) }?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            record("encode-decode-\(format.rawValue)", decoded?.width == 320 && decoded?.height == 220, "Production encoder and AppKit decoder; 320x220 generated opaque color fixture")
            if let data { try data.write(to: root.appendingPathComponent("fixture." + format.fileExtension)) }
            let representations = ImageEncoder.clipboardRepresentations(for: prepared, includeConfiguredFormat: true)
            ImageEncoder.writeImagePasteboard(board, representations: representations)
            record("private-pasteboard-\(format.rawValue)", board.data(forType: .png) != nil && board.data(forType: .tiff) != nil && board.data(forType: NSPasteboard.PasteboardType(format.utType.identifier)) != nil && board.data(forType: .fileURL) == nil, "Named private pasteboard, PNG/TIFF/configured representation; no sandbox file URL")
        }
        // These exercise the actual flattened annotation renderer. Interaction
        // tools are explicitly tracked as untested rather than fake drawings.
        let nonDrawing: Set<AnnotationTool> = [.select, .crop, .colorSampler]
        for tool in AnnotationTool.allCases {
            let name = String(describing: tool)
            if nonDrawing.contains(tool) {
                results.append(["name": "tool-\(name)", "status": "untested", "detail": "Interaction-only tool; renderer cannot establish responder/action behavior"])
                continue
            }
            let annotation = Annotation(tool: tool, startPoint: NSPoint(x: 65, y: 60), endPoint: NSPoint(x: 225, y: 155), color: .systemRed, strokeWidth: 6)
            annotation.points = [NSPoint(x: 65, y: 60), NSPoint(x: 110, y: 135), NSPoint(x: 165, y: 90), NSPoint(x: 225, y: 155)]
            // translateOverlay is a drawable annotation (see Annotation.draw).
            // Supplying text exercises that renderer only; it does not run a
            // translation provider, request a language pack, or validate UI.
            annotation.text = "Generated fixture"
            if tool == .text {
                // Committed text draws a cached attributed-text image, not the
                // plain text field used by translation overlays. Build it via
                // the same production re-render path used after formatting.
                annotation.attributedText = NSAttributedString(string: "Generated fixture", attributes: [
                    .font: NSFont.systemFont(ofSize: 20),
                    .foregroundColor: NSColor.white
                ])
                annotation.textDrawRect = NSRect(x: 65, y: 60, width: 180, height: 60)
                record("prepare-text-render", annotation.reRenderTextImage() && annotation.textImage != nil, "Production committed attributed-text image re-render; live text editing remains separate")
            }
            annotation.number = 7
            annotation.sourceImage = source
            annotation.sourceImageBounds = NSRect(x: 0, y: 0, width: 320, height: 220)
            annotation.stampImage = fixtureStamp()
            annotation.bakePixelate()
            annotation.bakeLoupe()
            if tool == .pixelate || tool == .blur || tool == .loupe {
                record("bake-\(name)", annotation.bakedBlurNSImage != nil, "Production source-image effect bake before flattened export")
            }
            let output = raster { context in
                source.draw(in: NSRect(x: 0, y: 0, width: 320, height: 220))
                if tool == .highlight { Annotation.drawHighlightDim(for: [annotation], in: NSRect(x: 0, y: 0, width: 320, height: 220)) }
                annotation.draw(in: context)
            }
            let before = source.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))
            let after = output.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))
            var changed = 0
            if let before, let after {
                for y in 0..<220 { for x in 0..<320 {
                    if before.colorAt(x: x, y: y) != after.colorAt(x: x, y: y) { changed += 1 }
                } }
            }
            record("render-\(name)", changed > 20, "\(changed) pixels changed in flattened native annotation render; no mouse/keyboard acceptance implied" + (tool == .translateOverlay ? "; supplied translated text only, translation service untested" : ""))
            if let cg = output.cgImage(forProposedRect: nil, context: nil, hints: nil), let png = ImageEncoder.encodeWithCGImageDestination(cgImage: cg, type: "public.png", lossyQuality: nil) {
                try png.write(to: root.appendingPathComponent("tool-\(name).png"))
            }
        }
        let payload = "https://example.invalid/quickshot-generated-fixture"
        let filter = CIFilter(name: "CIQRCodeGenerator")!
        filter.setValue(Data(payload.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        if let qr = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)), let cg = CIContext().createCGImage(qr, from: qr.extent) {
            let decoded = VisionOCR.detectQRCodes(cgImage: cg)
            record("qr-production-decode", decoded.map(\.value) == [payload], "Generated CI QR decoded through VisionOCR; destination never opened")
        } else { record("qr-production-decode", false, "QR fixture generation failed") }
        let pin = PinWindowController(image: source)
        pin.delegate = self
        let oldVisible = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
        pin.show()
        let newPins = NSApp.windows.filter { $0.isVisible && !oldVisible.contains($0.windowNumber) }
        let floating = newPins.contains { $0.level == .floating && $0.collectionBehavior.contains(.canJoinAllSpaces) }
        pin.close()
        record("pin-show-close", floating && pinClosed && newPins.allSatisfy { !$0.isVisible }, "Generated-image floating panel appears, advertises all-spaces policy and closes with delegate callback; actual Space switch untested")
        let thumbnail = FloatingThumbnailController(image: source)
        var dismissed = false
        thumbnail.onDismiss = { dismissed = true }
        thumbnail.show(at: NSScreen.preferredVisibleFrame.origin, corner: .bottomLeft)
        let shown = thumbnail.windowNumber != nil
        thumbnail.hideWindow(); thumbnail.showWindow(); thumbnail.dismiss()
        record("thumbnail-show-hide-dismiss", shown && dismissed && thumbnail.windowNumber == nil, "Generated-image thumbnail lifecycle; action clicks and timer untested")
        let report: [String: Any] = ["diagnostic": "quickshot-feature-check", "status": results.contains { $0["status"] as? String == "failed" } ? "failed" : "passed-with-explicit-gaps", "toolCount": AnnotationTool.allCases.count, "results": results, "untested": ["scroll capture production stitching is private and screen-capture coupled", "capture modes/countdown/multiple displays", "tool mouse/keyboard/responder interactions", "live translation/language packs", "history/workflows covered by separate probes", "pin Space switching/resize/opacity", "thumbnail timer/context actions"], "safety": ["generalPasteboardAccess": false, "screenCapture": false, "historyAccess": false, "persistentPreferenceChanges": false, "network": false]]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: root.appendingPathComponent("report.json"))
        print("QUICKSHOT_FEATURE_CHECK_REPORT \(root.appendingPathComponent("report.json").path)")
    }

    private func raster(_ draw: (NSGraphicsContext) -> Void) -> NSImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 220, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 1280, bitsPerPixel: 32)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = context
        draw(context)
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: 320, height: 220)); image.addRepresentation(rep)
        return image
    }
    private func fixture() -> NSImage {
        raster { _ in
            for y in stride(from: 0, to: 220, by: 10) { for x in stride(from: 0, to: 320, by: 10) {
                NSColor(calibratedRed: CGFloat(x % 70) / 70, green: CGFloat(y % 60) / 60, blue: 0.6, alpha: 1).setFill()
                NSRect(x: x, y: y, width: 10, height: 10).fill()
            } }
        }
    }
    private func fixtureStamp() -> NSImage {
        raster { _ in NSColor.systemYellow.setFill(); NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: 320, height: 220)).fill() }
    }
}
#endif
