import Cocoa

enum QuickShotTheme {
    // Rosé Pine Dawn + Pine. Keep these centralized so QuickShot chrome, the
    // editor overlay, HUDs and settings all move together.
    static let sidebar = color(0xFAF4ED)
    static let main = color(0xFFFAF3)
    static let composer = color(0xFFFAF3)
    static let selected = color(0xF2E9E1)
    static let hover = color(0xF4EDE8)
    static let hairline = color(0xDFDAD9)
    static let controlLine = color(0xDFDAD9)
    static let primaryText = color(0x464261)
    static let secondaryText = color(0x65617F)
    static let icon = color(0x797593)
    static let disabledIcon = color(0x9893A5)
    static let accent = color(0x286983)
    static let accentTint = color(0xE5E9E6)
    static let primaryButton = color(0x286983)
    static let primaryButtonHover = color(0x21586E)
    static let primaryInk = color(0xFFFAF3)
    static let love = color(0xB4637A)
    static let overlayDim = color(0x464261).withAlphaComponent(0.32)

    enum Radius {
        static let window: CGFloat = 16
        static let composer: CGFloat = 24
        static let hud: CGFloat = 22
        static let group: CGFloat = 14
        static let image: CGFloat = 14
        static let row: CGFloat = 10
        static let iconButton: CGFloat = 10
        static let tooltip: CGFloat = 8
        static let tile: CGFloat = 8
        static let pill: CGFloat = 999
    }

    enum Font {
        static let title = NSFont.systemFont(ofSize: 15, weight: .semibold)
        static let pane = NSFont.systemFont(ofSize: 22, weight: .semibold)
        static let body = NSFont.systemFont(ofSize: 13, weight: .medium)
        static let meta = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        static let metaBold = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        static let label = NSFont.systemFont(ofSize: 12, weight: .medium)
        static let numeric = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        static let caption = NSFont.systemFont(ofSize: 10.5, weight: .medium)
    }

    static func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255
        let g = CGFloat((hex >> 8) & 0xFF) / 255
        let b = CGFloat(hex & 0xFF) / 255
        return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    static func configureCardLayer(_ layer: CALayer?, radius: CGFloat = Radius.group) {
        layer?.backgroundColor = main.cgColor
        layer?.cornerRadius = radius
        layer?.borderWidth = 1
        layer?.borderColor = controlLine.cgColor
    }

    static func styleSecondaryButton(_ button: NSButton) {
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.font = Font.label
        button.contentTintColor = primaryText
        button.wantsLayer = true
        button.layer?.backgroundColor = composer.cgColor
        button.layer?.cornerRadius = 17
        button.layer?.borderWidth = 1
        button.layer?.borderColor = controlLine.cgColor
        button.setAccessibilityLabel(button.title)
    }

    static func stylePrimaryButton(_ button: NSButton) {
        styleSecondaryButton(button)
        button.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        button.contentTintColor = primaryInk
        button.layer?.backgroundColor = primaryButton.cgColor
        button.layer?.borderWidth = 0
    }
}
