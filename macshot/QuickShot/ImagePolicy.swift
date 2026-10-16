import Foundation
import ImageIO

nonisolated enum QSImagePolicy {
    static func accept(width: Int, height: Int) -> Bool { width > 0 && height > 0 && width <= 20_000 && height <= 20_000 && width <= 40_000_000 / height }
    static func validate(_ data: Data) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary), let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int, accept(width: width, height: height) else { throw QSError.message("Image is invalid or exceeds the 40-megapixel history limit.") }
    }
}

extension QSImagePolicy {
    static func png(_ data: Data) throws -> Data {
        if Array(data.prefix(8)) == [137, 80, 78, 71, 13, 10, 26, 10] { return data }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw QSError.message("Cannot decode clipboard image.") }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else { throw QSError.message("Cannot encode PNG.") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw QSError.message("PNG encoding failed.") }
        return output as Data
    }
}
