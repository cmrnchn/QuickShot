import Cocoa

@MainActor
final class QSClipboardMonitor {
    private let pasteboard: NSPasteboard
    private let source: () -> NSRunningApplication?
    private var timer: Timer?
    private var observed: Int
    var ownChange: Int?
    var paused = false
    var excludedApps: Set<String> = []
    var onItem: ((QSClipboardItem) -> Void)?
    var onError: ((String) -> Void)?
    init(pasteboard: NSPasteboard = .general, source: @escaping () -> NSRunningApplication? = { NSWorkspace.shared.frontmostApplication }) {
        self.pasteboard = pasteboard; self.source = source; observed = pasteboard.changeCount
    }
    func start() {
        stop()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }
    func stop() { timer?.invalidate(); timer = nil }
    func poll() {
        let generation = pasteboard.changeCount
        guard generation != observed else { return }; observed = generation
        let app = source()
        guard !paused, !excludedApps.contains(app?.bundleIdentifier ?? "") else { return }
        let types = (pasteboard.types ?? []).map(\.rawValue)
        guard QSClipboardPolicy.accept(types: types, before: generation, after: generation, own: ownChange) else { return }
        do {
            let item: QSClipboardItem?
            let name = app?.localizedName ?? "Clipboard"
            if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
                item = QSClipboardItem(files: urls, source: name)
            } else if let png = pasteboard.data(forType: .png) {
                let captureID = pasteboard.string(forType: NSPasteboard.PasteboardType("com.cameroncohen.quickshot.capture"))
                item = try QSClipboardItem(image: png, source: name, captureID: captureID)
            } else if let tiff = pasteboard.data(forType: .tiff) {
                item = try QSClipboardItem(image: tiff, source: name)
            } else if let text = pasteboard.string(forType: .string), !text.isEmpty {
                let html = pasteboard.data(forType: .html)
                let boundedHTML = (html?.count ?? 0) <= 1_048_576 ? html : nil
                item = try QSClipboardItem(text: text, source: name, richData: pasteboard.data(forType: .rtf), htmlData: boundedHTML)
            } else { item = nil }
            guard QSClipboardPolicy.accept(types: types, before: generation, after: pasteboard.changeCount, own: ownChange) else { return }
            if let item { onItem?(item) }
        } catch { onError?(error.localizedDescription) }
    }
}
