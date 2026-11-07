#if QUICKSHOT
import Cocoa

/// Generated-only native window fixture. Copy uses a private pasteboard and
/// export uses the normal user-selected destination; no history is initialized.
@MainActor
final class QSWindowCheckDelegate: NSObject, NSApplicationDelegate, PinWindowControllerDelegate {
    private var sections: ScrollCaptureSectionsController?
    private var pin: PinWindowController?
    private var board: NSPasteboard?
    private var waitingForExport = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            NSApp.setActivationPolicy(.regular)
            let board = NSPasteboard(name: NSPasteboard.Name("QuickShotWindowCheck-" + UUID().uuidString))
            self.board = board
            let longImage = try generatedImage(width: 1100, height: 6200, pin: false)
            guard let sections = ScrollCaptureSectionsController(image: longImage, pasteboard: board) else {
                throw QSError.message("Could not prepare generated sections")
            }
            self.sections = sections
            // Only this disposable generated fixture bypasses the unsaved-original
            // prompt. Normal captures still require a confirmed durable copy.
            sections.markOriginalPersisted()
            sections.onClose = { [weak self] in
                guard let self else { return }
                self.logClipboard()
                self.sections = nil
                self.finishIfClosed()
            }
            sections.show()

            let previousWindows = Set(NSApp.windows.map(\.windowNumber))
            let pin = PinWindowController(image: try generatedImage(width: 320, height: 200, pin: true))
            self.pin = pin
            pin.delegate = self
            pin.show()
            if let window = NSApp.windows.first(where: { !previousWindows.contains($0.windowNumber) && $0.isVisible }) {
                if let screen = window.screen ?? NSScreen.main {
                    let frame = screen.visibleFrame
                    window.setFrameOrigin(NSPoint(x: frame.maxX - window.frame.width - 24,
                                                   y: frame.maxY - window.frame.height - 24))
                }
                log("QS_WINDOW_CHECK_PIN", ["windowNumber": window.windowNumber,
                    "visible": window.isVisible, "frame": NSStringFromRect(window.frame),
                    "collectionBehavior": window.collectionBehavior.rawValue,
                    "level": window.level.rawValue, "hidesOnDeactivate": window.hidesOnDeactivate,
                    "alpha": window.alphaValue, "scale": window.backingScaleFactor])
            } else {
                throw QSError.message("Generated pin window was not visible")
            }
            log("QS_WINDOW_CHECK_READY", ["sourcePixels": [1100, 6200], "pinPixels": [320, 200],
                "privatePasteboard": board.name.rawValue,
                "screens": NSScreen.screens.map { screen in
                    ["name": screen.localizedName, "frame": NSStringFromRect(screen.frame),
                     "visibleFrame": NSStringFromRect(screen.visibleFrame), "scale": screen.backingScaleFactor] as [String: Any]
                }, "limits": "Spaces visibility requires the human to switch Spaces and confirm the generated pin remains visible."])
        } catch {
            log("QS_WINDOW_CHECK_ERROR", ["error": error.localizedDescription])
            NSApp.terminate(nil)
        }
    }

    private func generatedImage(width: Int, height: Int, pin: Bool) throws -> NSImage {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let pixels = CGContext(data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw QSError.message("Could not create generated sRGB pixels")
        }
        let context = NSGraphicsContext(cgContext: pixels, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        defer { NSGraphicsContext.restoreGraphicsState() }
        let rowHeight = pin ? height : 250
        let count = (height + rowHeight - 1) / rowHeight
        for row in 0..<count {
            let y = CGFloat(height - (row + 1) * rowHeight)
            NSColor(srgbRed: row % 2 == 0 ? 0.89 : 0.78, green: 0.94, blue: 0.96, alpha: 1).setFill()
            NSRect(x: 0, y: y, width: CGFloat(width), height: CGFloat(rowHeight)).fill()
            let heading = pin ? "GENERATED PIN TEST" : String(format: "GENERATED ROW %02d · top pixel %d", row + 1, row * rowHeight)
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: pin ? 19 : 30, weight: .bold), .foregroundColor: NSColor.black]
            (heading as NSString).draw(at: NSPoint(x: 22, y: max(18, y + CGFloat(rowHeight) - 55)), withAttributes: attributes)
            if pin {
                ("Switch Spaces, then return.\nDrag · scroll to zoom.\nClose when checks are done." as NSString).draw(
                    in: NSRect(x: 22, y: 25, width: 280, height: 100),
                    withAttributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black])
            }
        }
        guard let image = pixels.makeImage() else { throw QSError.message("Could not finish generated pixels") }
        return NSImage(cgImage: image, size: NSSize(width: width, height: height))
    }

    private func logClipboard() {
        guard let board else { return }
        var payload: [String: Any] = ["types": board.types?.map(\.rawValue) ?? [], "generalPasteboardTouched": false]
        for (name, type) in [("png", NSPasteboard.PasteboardType.png), ("tiff", .tiff)] {
            if let data = board.data(forType: type), let rep = NSBitmapImageRep(data: data) {
                payload[name] = ["width": rep.pixelsWide, "height": rep.pixelsHigh, "bytes": data.count]
            }
        }
        log("QS_WINDOW_CHECK_PRIVATE_CLIPBOARD", payload)
    }

    private func log(_ label: String, _ payload: [String: Any]) {
        let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        print(label + "=" + (data.map { String(decoding: $0, as: UTF8.self) } ?? "{}"))
        fflush(stdout)
    }

    func pinWindowDidClose(_ controller: PinWindowController) {
        pin = nil
        log("QS_WINDOW_CHECK_PIN_CLOSED", [:])
        finishIfClosed()
    }

    private func finishIfClosed() {
        if sections == nil && pin == nil { NSApp.terminate(nil) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let sections, sections.hasPendingWork else { return .terminateNow }
        if !waitingForExport {
            waitingForExport = true
            Task { @MainActor in
                await sections.waitForPendingWork()
                waitingForExport = false
                sender.terminate(nil)
            }
        }
        return .terminateCancel
    }
}
#endif
