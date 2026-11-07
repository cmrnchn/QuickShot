import Cocoa
import ImageIO
import XCTest

final class NativeImageFileLoadingTests: XCTestCase {
    private func fixture() throws -> CGImage {
        let bytes = Data(Array(repeating: [UInt8(204), 51, 26, 255], count: 40 * 24).flatMap { $0 })
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        return try XCTUnwrap(CGImage(width: 40, height: 24, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: 160, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    private func encoded(_ type: String) throws -> Data {
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try fixture(), [kCGImageDestinationLossyCompressionQuality: 1] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testPNGAndJPEGDecodeWithActualDimensionsAndPixels() throws {
        for (type, ext) in [("public.png", "png"), ("public.jpeg", "jpg")] { try assertDecodes(encoded(type), extension: ext) }
    }

    func testAVIFLoadsThroughNativeAppKitFileLoaderWhenAvailable() throws {
        guard (CGImageDestinationCopyTypeIdentifiers() as NSArray).contains("public.avif") else {
            throw XCTSkip("This OS does not encode AVIF")
        }
        let source = try fixture()
        let data = try XCTUnwrap(ImageEncoder.encodeWithCGImageDestination(cgImage: source, type: "public.avif", lossyQuality: 1))
        print("AVIF native NSImage(data:) available: \(NSImage(data: data) != nil)")
        try assertDecodes(data, extension: "avif")
    }

    private func assertDecodes(_ data: Data, extension fileExtension: String = "png") throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(fileExtension)
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        print("Native NSImage(contentsOf:) available: \(NSImage(contentsOf: url) != nil)")
        let image = try XCTUnwrap(NSImage(contentsOf: url))
        let pixels = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(pixels.width, 40)
        XCTAssertEqual(pixels.height, 24)
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 24, bitsPerComponent: 8,
            bytesPerRow: 160, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(pixels, in: CGRect(x: 0, y: 0, width: 40, height: 24))
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let offset = (12 * 40 + 20) * 4
        XCTAssertEqual(Double(bytes[offset]) / 255, 0.8, accuracy: 0.06)
        XCTAssertEqual(Double(bytes[offset + 1]) / 255, 0.2, accuracy: 0.06)
        XCTAssertEqual(Double(bytes[offset + 2]) / 255, 0.1, accuracy: 0.06)
    }

    func testMalformedAndMissingFilesAreRejected() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertNil(NSImage(contentsOf: url))
        try Data("not an image".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(NSImage(contentsOf: url))
    }
}
