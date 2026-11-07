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
    let original: CGImage
    let sections: [Region]
    var pixelWidth: Int { original.width }
    var pixelHeight: Int { original.height }

    init?(image: NSImage, maximumEdge: Int = 2000, overlap: Int = 100) {
        guard let original = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        self.original = original
        sections = Self.regions(width: original.width, height: original.height, maximumEdge: maximumEdge, overlap: overlap)
    }

    static func regions(width: Int, height: Int, maximumEdge: Int = 2000, overlap: Int = 100) -> [Region] {
        guard width > 0, height > 0 else { return [] }
        let edge = max(1, maximumEdge)
        let step = max(1, edge - max(0, min(overlap, edge - 1)))
        func starts(_ length: Int) -> [Int] {
            guard length > edge else { return [0] }
            var result = [0]
            while let last = result.last, last + edge < length {
                result.append(min(last + step, length - edge))
            }
            return result
        }
        var result: [Region] = []
        for y in starts(height) { for x in starts(width) {
            result.append(Region(order: result.count + 1, x: x, y: y,
                                 width: min(edge, width - x), height: min(edge, height - y)))
        } }
        return result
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
