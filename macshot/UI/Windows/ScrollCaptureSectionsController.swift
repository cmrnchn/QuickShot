import Cocoa

/// Owner retains this controller until onClose, like the OCR result window.
final class ScrollCaptureSectionsController: NSObject, NSWindowDelegate {
    var onClose: (() -> Void)?
    private let capture: ScrollCaptureSections
    private let pasteboard: NSPasteboard
    private var originalPersisted = false
    private var panel: NSPanel!
    private let preview = NSImageView()
    private let counter = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let previous = NSButton(title: "←", target: nil, action: nil)
    private let next = NSButton(title: "→", target: nil, action: nil)
    private let save = NSButton(title: L("Save all…"), target: nil, action: nil)
    private var index = 0
    private var exporting = false
    var hasPendingWork: Bool { exporting }

    func waitForPendingWork() async {
        while exporting { try? await Task.sleep(nanoseconds: 50_000_000) }
    }

    func markOriginalPersisted() { originalPersisted = true }

    func confirmCanClose() -> Bool {
        guard !exporting else { return false }
        guard !originalPersisted else { return true }
        let alert = NSAlert()
        alert.messageText = L("Save this scroll capture before closing?")
        alert.informativeText = L("The full original has not been saved. Save all keeps the original and every section.")
        alert.addButton(withTitle: L("Save all…"))
        alert.addButton(withTitle: L("Discard"))
        alert.addButton(withTitle: L("Cancel"))
        switch alert.runModal() {
        case .alertFirstButtonReturn: saveAll(); return false
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { confirmCanClose() }

    convenience init?(image: NSImage, pasteboard: NSPasteboard = .general) {
        guard let capture = ScrollCaptureSections(image: image) else { return nil }
        self.init(capture: capture, pasteboard: pasteboard)
    }

    init(capture: ScrollCaptureSections, pasteboard: NSPasteboard = .general) {
        self.capture = capture
        self.pasteboard = pasteboard
        super.init()
        buildWindow()
        updatePreview()
    }

    /// Point size for a section. Pixel dimensions used as points make a 2000px
    /// section a 2000pt image, which is taller than the screen on a retina display.
    static func previewPointSize(pixelWidth: Int, pixelHeight: Int, scale: CGFloat) -> NSSize {
        let safe = max(scale, 1)
        return NSSize(width: CGFloat(pixelWidth) / safe, height: CGFloat(pixelHeight) / safe)
    }

    /// 600×650 centered in the visible screen, shrunk to the screen when it is smaller.
    static func fittedFrame(visibleFrame: NSRect,
                             preferredSize: NSSize = NSSize(width: 600, height: 650)) -> NSRect {
        guard visibleFrame.width > 1, visibleFrame.height > 1 else {
            return NSRect(origin: .zero, size: preferredSize)
        }
        let width = min(preferredSize.width, visibleFrame.width)
        let height = min(preferredSize.height, visibleFrame.height)
        return NSRect(x: visibleFrame.midX - width / 2,
                      y: visibleFrame.midY - height / 2,
                      width: width,
                      height: height)
    }

    func showWarning(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Scroll capture ended"
        alert.informativeText = message
        alert.beginSheetModal(for: panel)
    }

    func show() {
        // Scroll capture dismisses the overlay by returning to a menu-bar app and
        // giving focus back. A titled window only stays in front if we become a
        // regular app again first, the same way the annotation editor does.
        NSApp.setActivationPolicy(.regular)
        applyFittedFrame()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func buildWindow() {
        panel = ScrollSectionsPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 650),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.title = L("Scroll capture sections")
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        #if QUICKSHOT
        QSTheme.applyWindow(panel)
        #endif
        let material = NSVisualEffectView()
        material.material = .windowBackground
        material.blendingMode = .behindWindow
        panel.contentView = material
        let title = capture.sections.count == 1 ? L("Copy") : L("Copy section")
        let copy = NSButton(title: title, target: self, action: #selector(copyCurrent))
        copy.keyEquivalent = "c"
        copy.keyEquivalentModifierMask = .command
        for button in [previous, next, copy, save] { button.bezelStyle = .rounded }
        previous.target = self
        previous.action = #selector(goPrevious)
        next.target = self
        next.action = #selector(goNext)
        save.target = self
        save.action = #selector(saveAll)
        counter.font = .systemFont(ofSize: 13, weight: .medium)
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let controls = NSStackView(views: [previous, counter, next, spacer, copy, save])
        controls.spacing = 8
        controls.alignment = .centerY
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.imageAlignment = .alignCenter
        // The section image must scale down inside the window. Its intrinsic
        // size must not resize the window.
        preview.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        preview.setContentCompressionResistancePriority(.init(1), for: .vertical)
        preview.setContentHuggingPriority(.init(1), for: .horizontal)
        preview.setContentHuggingPriority(.init(1), for: .vertical)
        preview.wantsLayer = true
        preview.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.08).cgColor
        preview.layer?.cornerRadius = 8
        let stack = NSStackView(views: [controls, detail, preview])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        material.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: material.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: material.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: material.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: material.bottomAnchor, constant: -14),
            controls.widthAnchor.constraint(equalTo: stack.widthAnchor),
            detail.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            preview.widthAnchor.constraint(equalTo: stack.widthAnchor),
            preview.heightAnchor.constraint(greaterThanOrEqualToConstant: 180)
        ])
        applyFittedFrame()
    }

    private func applyFittedFrame() {
        let visible = panel.screen?.visibleFrame ?? NSScreen.preferredVisibleFrame
        let fitted = Self.fittedFrame(visibleFrame: visible)
        panel.minSize = NSSize(width: min(420, fitted.width), height: min(380, fitted.height))
        panel.maxSize = NSSize(width: max(panel.minSize.width, visible.width),
                                height: max(panel.minSize.height, visible.height))
        panel.setFrame(fitted, display: panel.isVisible)
    }

    private func updatePreview() {
        let region = capture.sections[index]
        if let image = capture.crop(region) {
            let scale = panel.screen?.backingScaleFactor ?? NSScreen.preferred?.backingScaleFactor ?? 2
            preview.image = NSImage(cgImage: image, size: Self.previewPointSize(
                pixelWidth: image.width, pixelHeight: image.height, scale: scale))
        }
        counter.stringValue = String(format: L("%d of %d"), index + 1, capture.sections.count)
        detail.stringValue = "\(region.width) × \(region.height) px · " + L("Save all includes the full original · Overlapping sections in reading order")
        previous.isEnabled = index > 0
        next.isEnabled = index + 1 < capture.sections.count
    }

    @objc private func goPrevious() { if index > 0 { index -= 1; updatePreview() } }
    @objc private func goNext() { if index + 1 < capture.sections.count { index += 1; updatePreview() } }

    @objc private func copyCurrent() {
        do {
            guard let image = capture.crop(capture.sections[index]) else { return }
            let data = try ScrollCaptureSections.pngData(image)
            guard let tiff = NSBitmapImageRep(cgImage: image).representation(using: .tiff, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            let item = NSPasteboardItem()
            guard item.setData(data, forType: .png), item.setData(tiff, forType: .tiff) else {
                throw CocoaError(.fileWriteUnknown)
            }
            pasteboard.clearContents()
            guard pasteboard.writeObjects([item]) else { throw CocoaError(.fileWriteUnknown) }
        } catch { showError(error) }
    }

    @objc private func saveAll() {
        guard !exporting else { return }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.canCreateDirectories = true
        picker.allowsMultipleSelection = false
        picker.prompt = L("Save here")
        picker.message = L("Creates a folder containing the full original, numbered PNG sections, and their pixel bounds.")
        picker.beginSheetModal(for: panel) { [weak self] response in
            guard let self = self, response == .OK, let url = picker.url else { return }
            self.exporting = true
            self.save.isEnabled = false
            self.save.title = L("Saving…")
            let capture = self.capture
            DispatchQueue.global(qos: .userInitiated).async {
                let scoped = url.startAccessingSecurityScopedResource()
                let result = Result { try capture.saveAll(in: url) }
                if scoped { url.stopAccessingSecurityScopedResource() }
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.exporting = false
                    self.save.isEnabled = true
                    self.save.title = L("Save all…")
                    switch result {
                    case .success(let folder):
                        self.originalPersisted = true
                        NSWorkspace.shared.activateFileViewerSelecting([folder])
                    case .failure(let error): self.showError(error)
                    }
                }
            }
        }
    }

    private func showError(_ error: Error) { NSAlert(error: error).beginSheetModal(for: panel) }

    func windowWillClose(_ notification: Notification) {
        preview.image = nil
        let completion = onClose
        onClose = nil
        completion?()
    }
}

private final class ScrollSectionsPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
