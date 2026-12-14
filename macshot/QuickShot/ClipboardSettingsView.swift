#if QUICKSHOT
import Cocoa

/// Clipboard controls are staged until Save; opening settings never changes monitoring.
@MainActor
final class QSClipboardSettingsView: NSView {
    init(coordinator: QSCoordinator, storageOnly: Bool = false) {
        super.init(frame: .zero)
        let pause = NSButton(checkboxWithTitle: "Pause clipboard monitoring", target: nil, action: nil)
        pause.state = coordinator.monitor.paused ? .on : .off
        let excluded = NSTextField(string: coordinator.monitor.excludedApps.sorted().joined(separator: ", "))
        let storage = QSUI.label("Loading storage limits…", size: 13)
        let plain = NSButton(checkboxWithTitle: "Always paste as plain text", target: nil, action: nil)
        plain.state = UserDefaults.standard.bool(forKey: QSPastePolicy.alwaysPlainDefaultsKey) ? .on : .off
        let feedback = QSUI.label("Changes apply when you save.", size: 12)
        func group(_ title: String, _ views: [NSView]) -> NSView {
            let content = QSUI.stack([QSUI.label(title, size: 16, bold: true)] + views, spacing: 8)
            views.forEach { $0.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
            let card = QSUI.wrapped(content, inset: 14)
            QSUI.surface(card, color: NSColor.textBackgroundColor, radius: 8)
            return card
        }
        let storageCard = group("Local storage", [storage, QSUI.label("Pinned items are retained outside the rolling history limit. Review items in History before deleting them.", size: 12), QSButton("Open History") { [weak coordinator] in coordinator?.showShelf() }])
        var rows: [NSView] = [QSUI.label(storageOnly ? "Storage" : "Clipboard", size: 22, bold: true)]
        if !storageOnly {
            rows += [group("Monitoring", [pause, QSUI.label("Copied content stays on this Mac. Concealed password-manager clipboard items are skipped.", size: 12)]), group("Paste", [plain, QSUI.label("Shift swaps this while History is open. Images stay images, and a link keeps its address.", size: 12)]), group("Appearance", [QSUI.label("Open History from the menu bar or its shortcut. Copying does not automatically open it.", size: 13)]), group("Excluded apps", [QSUI.label("Application bundle IDs, separated by commas", size: 12), excluded])]
        }
        rows.append(storageCard)
        if !storageOnly {
            let save = QSButton("Save clipboard settings") { [weak coordinator, weak pause, weak excluded, weak plain, weak feedback] in
                guard let coordinator, let pause, let excluded else { return }
                coordinator.monitor.paused = pause.state == .on
                coordinator.monitor.excludedApps = Set(excluded.stringValue.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
                UserDefaults.standard.set(coordinator.monitor.paused, forKey: "qsPaused")
                UserDefaults.standard.set(Array(coordinator.monitor.excludedApps), forKey: "qsExcludedApps")
                UserDefaults.standard.set(plain?.state == .on, forKey: QSPastePolicy.alwaysPlainDefaultsKey)
                feedback?.stringValue = "Clipboard settings saved."
            }
            save.isPrimary = true; rows += [QSUI.stack([save, feedback], vertical: false)]
        }
        let stack = NSStackView(views: rows); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        let document = FlippedDocument(); scroll.documentView = document
        stack.translatesAutoresizingMaskIntoConstraints = false; document.addSubview(stack)
        document.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor), stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 24), stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -24), stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 24), stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24)])
        rows.forEach { $0.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        QSUI.pin(scroll, to: self)
        Task { [weak coordinator, weak storage] in
            guard let coordinator else { return }
            let maximumCount = await coordinator.store.maximumCount
            let maximumBytes = await coordinator.store.maximumBytes
            let pinned = coordinator.items.filter(\.pinned).reduce(0) { $0 + $1.byteCount }
            let total = coordinator.items.reduce(0) { $0 + $1.byteCount }
            storage?.stringValue = "History: up to \(maximumCount) unpinned items / \(ByteCountFormatter.string(fromByteCount: Int64(maximumBytes), countStyle: .file)).\nCurrent items: \(coordinator.items.count) · \(ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file))\nPinned storage: \(ByteCountFormatter.string(fromByteCount: Int64(pinned), countStyle: .file))"
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private final class FlippedDocument: NSView { override var isFlipped: Bool { true } }
}
#endif
