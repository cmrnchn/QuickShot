import Cocoa

/// Native equivalents of the approved Figma Linen, ink and glass tokens.
enum QSTheme {
    static let linen = NSColor(name: "QuickShotLinen") { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.13, green: 0.14, blue: 0.135, alpha: 1)
            : NSColor(srgbRed: 241/255, green: 239/255, blue: 234/255, alpha: 1)
    }
    static let ink = NSColor(srgbRed: 39/255, green: 45/255, blue: 43/255, alpha: 1)
    static let cardWidth: CGFloat = 202
    static let cardHeight: CGFloat = 126
    static let panelRadius: CGFloat = 22

    @MainActor static func applyWindow(_ window: NSWindow) {
        window.titlebarAppearsTransparent = true
        window.backgroundColor = linen
        window.toolbarStyle = .unifiedCompact
    }
}

