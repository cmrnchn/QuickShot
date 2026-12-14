import Cocoa
import ImageIO
import UniformTypeIdentifiers

/// Pixel coordinates are top-left based. Only the original and the current crop
/// are retained; export encodes each section before moving to the next.
final class ScrollCaptureSections: @unchecked Sendable {
    struct Region: Codable, Equatable {
        let order: Int
        let x: Int
        let y: Int
        let width: Int
        let height: Int
        var xEnd: Int { x + width }
        var yEnd: Int { y + height }
        var filename: String { String(format: "section-%03d.png", order) }
        private enum CodingKeys: String, CodingKey { case order, x, y, width, height, filename }
        init(order: Int, x: Int, y: Int, width: Int, height: Int) {
            self.order = order; self.x = x; self.y = y; self.width = width; self.height = height
        }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            order = try values.decode(Int.self, forKey: .order)
            x = try values.decode(Int.self, forKey: .x)
            y = try values.decode(Int.self, forKey: .y)
            width = try values.decode(Int.self, forKey: .width)
            height = try values.decode(Int.self, forKey: .height)
        }
        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(order, forKey: .order)
            try values.encode(x, forKey: .x)
            try values.encode(y, forKey: .y)
            try values.encode(width, forKey: .width)
            try values.encode(height, forKey: .height)
            try values.encode(filename, forKey: .filename)
        }
    }
    struct Manifest: Codable {
        let pixelWidth: Int
        let pixelHeight: Int
        let coordinateOrigin: String
        let original: String
        let sections: [Region]
    }
    /// One page taller than this is downscaled into unreadability when it is
    /// handed off as a single image. Taller captures are split first.
    static let readableMaximumHeight = 2000

    /// A page is one captured screen, unless that screen is already past the
    /// readable cap. An unknown viewport falls back to the cap.
    static func readablePageHeight(viewportPixels: Int, maximumHeight: Int = readableMaximumHeight) -> Int {
        let cap = max(1, maximumHeight)
        guard viewportPixels > 1 else { return cap }
        return min(viewportPixels, cap)
    }

    /// Shared band at each cut. A list row on a retina capture is taller than
    /// the old 100px seam, so the row has to sit whole inside the next page.
    static func pageOverlap(pageHeight: Int) -> Int {
        guard pageHeight > 1 else { return 0 }
        let seam = max(160, pageHeight / 6)
        return min(seam, max(1, pageHeight / 3))
    }

    let original: CGImage
    let sections: [Region]
    var pixelWidth: Int { original.width }
    var pixelHeight: Int { original.height }

    init?(image: NSImage, maximumHeight: Int = 2000, overlap: Int = 100) {
        guard let original = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        self.original = original
        sections = Self.regions(width: original.width, height: original.height, maximumHeight: maximumHeight, overlap: overlap)
    }

    /// Full-width strips stacked from the top. A wide capture stays one piece across;
    /// only the height is split, with a small overlap so neighboring strips share a seam.
    static func regions(width: Int, height: Int, maximumHeight: Int = 2000, overlap: Int = 100) -> [Region] {
        guard width > 0, height > 0 else { return [] }
        let edge = max(1, maximumHeight)
        let step = max(1, edge - max(0, min(overlap, edge - 1)))
        var starts = [0]
        if height > edge {
            while let last = starts.last, last + edge < height {
                starts.append(min(last + step, height - edge))
            }
        }
        return starts.enumerated().map { index, y in
            Region(order: index + 1, x: 0, y: y, width: width, height: min(edge, height - y))
        }
    }

    /// One column on the right edge, first clip at the top. Every clip stays
    /// inside the visible frame, scaled down together when the stack is taller
    /// than the screen. `aspects` are width / height.
    static func clipFrames(aspects: [CGFloat],
                           visibleFrame: NSRect,
                           maxWidth: CGFloat = 220,
                           padding: CGFloat = 16,
                           gap: CGFloat = 6) -> [NSRect] {
        guard !aspects.isEmpty, visibleFrame.width > 1, visibleFrame.height > 1 else { return [] }
        let gaps = CGFloat(aspects.count - 1) * gap
        let availableHeight = max(1, visibleFrame.height - padding * 2 - gaps)
        let availableWidth = max(1, min(maxWidth, visibleFrame.width - padding * 2))
        let naturalHeights = aspects.map { availableWidth / max($0, 0.05) }
        let scale = min(1, availableHeight / naturalHeights.reduce(0, +))
        let width = availableWidth * scale
        var y = visibleFrame.maxY - padding
        let x = visibleFrame.maxX - padding - width
        return naturalHeights.map { natural in
            let height = natural * scale
            y -= height
            let frame = NSRect(x: x, y: y, width: width, height: height)
            y -= gap
            return frame
        }
    }

    func crop(_ region: Region) -> CGImage? {
        original.cropping(to: CGRect(x: region.x, y: region.y, width: region.width, height: region.height))
    }

    static func pngData(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }

    /// A new subfolder prevents overwriting any existing capture or personal file.
    func saveAll(in parent: URL) throws -> URL {
        let folder = parent.appendingPathComponent("Scroll capture \(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            try Self.writePNG(original, to: folder.appendingPathComponent("original.png"))
            for region in sections {
                try autoreleasepool {
                    guard let image = crop(region) else { throw CocoaError(.fileWriteUnknown) }
                    try Self.writePNG(image, to: folder.appendingPathComponent(region.filename))
                }
            }
            let manifest = Manifest(pixelWidth: pixelWidth, pixelHeight: pixelHeight,
                                    coordinateOrigin: "top-left", original: "original.png", sections: sections)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(manifest).write(to: folder.appendingPathComponent("manifest.json"), options: .atomic)
            return folder
        } catch {
            // This folder was created exclusively by this export.
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    private static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}
