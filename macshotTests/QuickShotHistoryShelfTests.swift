import Cocoa
import XCTest

final class QuickShotHistoryShelfTests: XCTestCase {
    func testShelfUsesWholeVisibleScreenAndLargerPreviewArea() {
        let visible = NSRect(x: 100, y: 50, width: 1512, height: 900)
        let frame = QSHistoryLayout.frame(in: visible)
        XCTAssertEqual(frame.width, visible.width); XCTAssertEqual(frame.minX, visible.minX)
        XCTAssertEqual(frame.minY, visible.minY); XCTAssertGreaterThanOrEqual(frame.height, 380)
        XCTAssertLessThanOrEqual(frame.maxY, visible.maxY)
    }
    func testImageOCRIsSearchableWithoutChangingImageType() throws {
        var item = try QSClipboardItem(text: "image fixture")
        item.kind = .image; item.text = nil; item.ocrText = "Local invoice 8472"
        XCTAssertTrue(item.matchesHistory(type: .image, query: "invoice", pinnedOnly: false))
        XCTAssertFalse(item.matchesHistory(type: .text, query: "invoice", pinnedOnly: false))
        XCTAssertFalse(item.matchesHistory(type: nil, query: "missing", pinnedOnly: false))
        XCTAssertFalse(item.matchesHistory(type: nil, query: "invoice", pinnedOnly: true))
    }
    func testOCRMetadataPersistsSeparatelyAndIgnoresStaleResults() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a7S8AAAAASUVORK5CYII=")!
        let item = try QSClipboardItem(image: png)
        let store = QSClipboardStore(directory: root)
        _ = try await store.insert(item)
        let stale = try await store.setOCR(item.id, hash: "wrong", text: "wrong text")
        XCTAssertNil(stale.first?.ocrText)
        _ = try await store.setOCR(item.id, hash: item.hash, text: "private local text")
        let restored = try await QSClipboardStore(directory: root).load()
        XCTAssertEqual(restored.first?.ocrText, "private local text")
        XCTAssertEqual(restored.first?.imageData, item.imageData)
        XCTAssertEqual(restored.first?.kind, .image)
        let index = try String(contentsOf: root.appendingPathComponent("index.json"))
        XCTAssertFalse(index.contains("private local text"))
        _ = try await store.remove(item.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(item.id.uuidString + ".ocr.txt").path))
    }
    func testCancelledOCRJobDoesNotStartRecognition() {
        let job = QSOnDeviceOCRJob(); job.cancel()
        XCTAssertThrowsError(try job.recognize(Data())) { XCTAssertTrue($0 is CancellationError) }
    }
}
