import Cocoa
import XCTest

final class ScrollCaptureSectionsTests: XCTestCase {
    func testTilesCoverPixelsInRowMajorOrderWithOverlapAndAlignedEnd() {
        let sections = ScrollCaptureSections.regions(width: 4100, height: 3900)
        XCTAssertEqual(sections.map(\.x), [0, 1900, 2100, 0, 1900, 2100])
        XCTAssertEqual(sections.map(\.y), [0, 0, 0, 1900, 1900, 1900])
        XCTAssertEqual(sections.last?.xEnd, 4100)
        XCTAssertEqual(sections.last?.yEnd, 3900)
        for y in stride(from: 0, to: 3900, by: 37) {
            for x in stride(from: 0, to: 4100, by: 41) {
                XCTAssertTrue(sections.contains { x >= $0.x && x < $0.xEnd && y >= $0.y && y < $0.yEnd })
            }
        }
    }

    func testOverlapIsAtLeastRequestedAndEdgesStayBounded() {
        let regions = ScrollCaptureSections.regions(width: 2100, height: 5801)
        let firstColumn = regions.filter { $0.x == 0 }
        for pair in zip(firstColumn, firstColumn.dropFirst()) {
            XCTAssertGreaterThanOrEqual(pair.0.yEnd - pair.1.y, 100)
        }
        XCTAssertEqual(firstColumn.last?.yEnd, 5801)
        XCTAssertTrue(regions.allSatisfy { $0.width <= 2000 && $0.height <= 2000 })
    }

    func testSmallImageHasOneUnscaledRegion() {
        XCTAssertEqual(ScrollCaptureSections.regions(width: 300, height: 600), [.init(order: 1, x: 0, y: 0, width: 300, height: 600)])
    }

    func testExportIncludesOriginalOrderedSectionsAndManifest() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 12, pixelsHigh: 24,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 48, bitsPerPixel: 32))
        let image = NSImage(size: NSSize(width: 6, height: 12))
        image.addRepresentation(bitmap)
        let capture = try XCTUnwrap(ScrollCaptureSections(image: image, maximumEdge: 10, overlap: 2))
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: parent) }
        let folder = try capture.saveAll(in: parent)
        let original = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: folder.appendingPathComponent("original.png"))))
        XCTAssertEqual(original.pixelsWide, 12)
        XCTAssertEqual(original.pixelsHigh, 24)
        let manifest = try JSONDecoder().decode(ScrollCaptureSections.Manifest.self,
            from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        XCTAssertEqual(manifest.coordinateOrigin, "top-left")
        XCTAssertEqual(manifest.sections, capture.sections)
        for region in manifest.sections {
            let png = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: folder.appendingPathComponent(region.filename))))
            XCTAssertEqual(png.pixelsWide, region.width)
            XCTAssertEqual(png.pixelsHigh, region.height)
        }
        let secondFolder = try capture.saveAll(in: parent)
        XCTAssertNotEqual(secondFolder, folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("original.png").path))
    }

    func testFailedExportLeavesExistingFilesUntouched() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 8, bitsPerPixel: 32))
        let image = NSImage(size: NSSize(width: 2, height: 2))
        image.addRepresentation(bitmap)
        let capture = try XCTUnwrap(ScrollCaptureSections(image: image))
        let existingFile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sentinel = Data("preserve this file".utf8)
        try sentinel.write(to: existingFile)
        defer { try? FileManager.default.removeItem(at: existingFile) }
        XCTAssertThrowsError(try capture.saveAll(in: existingFile))
        XCTAssertEqual(try Data(contentsOf: existingFile), sentinel)
    }

    func testCropPreservesPixelsAndUsesBackingPixelsOnRetinaImage() throws {
        let width = 16, height = 24
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height { for x in 0..<width {
            bytes[(y * width + x) * 4] = UInt8(x)
            bytes[(y * width + x) * 4 + 1] = UInt8(y)
        } }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        let source = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let retina = NSImage(cgImage: source, size: NSSize(width: 8, height: 12))
        let capture = try XCTUnwrap(ScrollCaptureSections(image: retina, maximumEdge: 10, overlap: 2))
        XCTAssertEqual(capture.pixelWidth, 16)
        XCTAssertEqual(capture.pixelHeight, 24)
        for region in capture.sections {
            let crop = try XCTUnwrap(capture.crop(region))
            XCTAssertEqual(crop.width, region.width)
            XCTAssertEqual(crop.height, region.height)
            let rep = NSBitmapImageRep(cgImage: crop)
            let color = try XCTUnwrap(rep.colorAt(x: 0, y: 0)?.usingColorSpace(.deviceRGB))
            XCTAssertEqual(color.redComponent, Double(region.x) / 255, accuracy: 0.001)
            XCTAssertEqual(color.greenComponent, Double(region.y) / 255, accuracy: 0.001)
        }
    }
}
