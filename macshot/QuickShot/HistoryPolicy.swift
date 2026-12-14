import Cocoa

nonisolated enum QSHistoryLayout {
    /// Two rows of the large cards, plus the search row and the action row.
    static let preferredHeight: CGFloat = 640
    /// Segment indexes after All and the six copy kinds.
    static let screenshotSegment = QSKind.allCases.count + 1
    static let gifSegment = QSKind.allCases.count + 2

    /// Full visible width, dropped from the top of the screen. A short display keeps the panel inside the visible frame.
    static func frame(in visible: NSRect) -> NSRect {
        let margin: CGFloat = 8
        let width = max(0, visible.width - margin * 2)
        let height = min(preferredHeight, max(0, visible.height - 24))
        let y = max(visible.minY, visible.maxY - margin - height)
        return NSRect(x: visible.minX + margin, y: y, width: width, height: height)
    }

    /// How many cards fit across the panel.
    static func columnCount(cardWidth: CGFloat, gap: CGFloat, boundsWidth: CGFloat) -> Int {
        guard cardWidth > 1, boundsWidth > 1 else { return 1 }
        return max(1, Int((boundsWidth + gap) / (cardWidth + gap)))
    }

    /// Card frames in reading order, top-left origin, y growing downward.
    static func cardFrames(count: Int, card: NSSize, gap: CGFloat, in bounds: NSSize) -> [NSRect] {
        guard count > 0, card.width > 1, card.height > 1, bounds.width > 1 else { return [] }
        let columns = columnCount(cardWidth: card.width, gap: gap, boundsWidth: bounds.width)
        return (0..<count).map { index in
            let column = index % columns
            let row = index / columns
            return NSRect(x: CGFloat(column) * (card.width + gap),
                          y: CGFloat(row) * (card.height + gap),
                          width: card.width, height: card.height)
        }
    }

    /// Kind segment, or nil for All, Screenshots, and GIFs. Those three filter on capture identity instead.
    static func kindFilter(segment: Int) -> QSKind? {
        let index = segment - 1
        guard QSKind.allCases.indices.contains(index) else { return nil }
        return QSKind.allCases[index]
    }

    /// Screenshots are captures and scroll groups. GIFs are captures whose file is still a GIF.
    static func matchesSegment(_ segment: Int, captureID: String?, groupID: String?, isGIF: Bool) -> Bool {
        if segment == screenshotSegment { return captureID != nil || groupID != nil }
        if segment == gifSegment { return isGIF }
        return true
    }

    /// A click closes the shelf only when it lands outside the panel. Menus, alerts, and an in-progress drag stay up.
    static func shouldClose(clickInside: Bool, menuTracking: Bool, modal: Bool, dragging: Bool) -> Bool {
        !clickInside && !menuTracking && !modal && !dragging
    }

    /// Screenshot-history ids that are not already clipboard cards.
    static func missingCaptureIDs(historyIDs: [String], presentCaptureIDs: Set<String>) -> [String] {
        historyIDs.filter { !presentCaptureIDs.contains($0) }
    }
}

/// How a capture is labeled and colored. A scroll group and the long stitched
/// image are different kinds, so they do not share the still-image chip.
nonisolated enum QSCaptureMark: Equatable {
    case image
    case gif
    case longScroll
    case scrollGroup(Int)

    var title: String {
        switch self {
        case .image: return "Image"
        case .gif: return "GIF"
        case .longScroll: return "Long"
        case .scrollGroup(let count): return "Scroll · \(count)"
        }
    }

    var color: NSColor {
        switch self {
        case .image: return .systemBlue
        case .gif: return .systemPink
        case .longScroll: return .systemOrange
        case .scrollGroup: return .systemTeal
        }
    }

    static func history(fileExtension: String, captureKind: String?) -> QSCaptureMark {
        if fileExtension.lowercased() == "gif" { return .gif }
        if captureKind == "scroll" { return .longScroll }
        return .image
    }

    /// A scroll group wins over the long image. Clipboard items that are not
    /// captures return nil and keep their own kind chip.
    static func shelf(groupCount: Int, fileExtension: String?, captureKind: String?, isCapture: Bool) -> QSCaptureMark? {
        if groupCount > 1 { return .scrollGroup(groupCount) }
        guard isCapture || fileExtension != nil else { return nil }
        return history(fileExtension: fileExtension ?? "png", captureKind: captureKind)
    }
}
