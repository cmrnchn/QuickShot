import Cocoa
import XCTest

final class QuickShotHistoryShelfTests: XCTestCase {
    func testShelfSpansTheVisibleScreen() {
        let visible = NSRect(x: 100, y: 50, width: 1512, height: 900)
        let frame = QSHistoryLayout.frame(in: visible)
        XCTAssertEqual(frame, NSRect(x: 108, y: 302, width: 1496, height: 640))
        XCTAssertEqual(frame.midX, visible.midX)
        XCTAssertTrue(visible.contains(frame))
    }
    func testShortScreenKeepsTheShelfInside() {
        let visible = NSRect(x: 0, y: 20, width: 800, height: 200)
        let frame = QSHistoryLayout.frame(in: visible)
        XCTAssertEqual(frame.width, 784)
        XCTAssertEqual(frame.height, 176)
        XCTAssertTrue(visible.contains(frame))
    }
    func testOutsideClickClosesAndMenuDragOrModalStayOpen() {
        XCTAssertTrue(QSHistoryLayout.shouldClose(clickInside: false, menuTracking: false, modal: false, dragging: false))
        XCTAssertFalse(QSHistoryLayout.shouldClose(clickInside: true, menuTracking: false, modal: false, dragging: false))
        XCTAssertFalse(QSHistoryLayout.shouldClose(clickInside: false, menuTracking: true, modal: false, dragging: false))
        XCTAssertFalse(QSHistoryLayout.shouldClose(clickInside: false, menuTracking: false, modal: true, dragging: false))
        XCTAssertFalse(QSHistoryLayout.shouldClose(clickInside: false, menuTracking: false, modal: false, dragging: true))
    }
    func testHistoryCardsReadLeftToRightThenDown() {
        let card = NSSize(width: 300, height: 248)
        let frames = QSHistoryLayout.cardFrames(count: 5, card: card, gap: 8, in: NSSize(width: 640, height: 600))
        XCTAssertEqual(QSHistoryLayout.columnCount(cardWidth: 300, gap: 8, boundsWidth: 640), 2)
        XCTAssertEqual(frames.map(\.origin), [
            NSPoint(x: 0, y: 0), NSPoint(x: 308, y: 0),
            NSPoint(x: 0, y: 256), NSPoint(x: 308, y: 256),
            NSPoint(x: 0, y: 512)
        ])
    }

    func testGIFCapturesAreTheirOwnHistoryFilter() {
        XCTAssertNil(QSHistoryLayout.kindFilter(segment: 0))
        XCTAssertEqual(QSHistoryLayout.kindFilter(segment: 5), .image)
        XCTAssertNil(QSHistoryLayout.kindFilter(segment: QSHistoryLayout.screenshotSegment))
        XCTAssertTrue(QSHistoryLayout.matchesSegment(QSHistoryLayout.screenshotSegment, captureID: "cap", groupID: nil, isGIF: false))
        XCTAssertTrue(QSHistoryLayout.matchesSegment(QSHistoryLayout.screenshotSegment, captureID: nil, groupID: "scroll", isGIF: false))
        XCTAssertFalse(QSHistoryLayout.matchesSegment(QSHistoryLayout.screenshotSegment, captureID: nil, groupID: nil, isGIF: false))
        XCTAssertTrue(QSHistoryLayout.matchesSegment(QSHistoryLayout.gifSegment, captureID: "cap", groupID: nil, isGIF: true))
        XCTAssertFalse(QSHistoryLayout.matchesSegment(QSHistoryLayout.gifSegment, captureID: "cap", groupID: nil, isGIF: false))
        XCTAssertTrue(QSHistoryLayout.matchesSegment(0, captureID: nil, groupID: nil, isGIF: false))
    }

    func testMissingCapturesAreTheOnesNotAlreadyOnTheShelf() {
        XCTAssertEqual(QSHistoryLayout.missingCaptureIDs(historyIDs: ["a", "b", "c"], presentCaptureIDs: ["b"]), ["a", "c"])
        XCTAssertTrue(QSHistoryLayout.missingCaptureIDs(historyIDs: ["a"], presentCaptureIDs: ["a"]).isEmpty)
    }
    func testShelfTitlesNameTheCopiedType() throws {
        XCTAssertEqual(QSKind.text.shelfTitle, "Text")
        XCTAssertEqual(QSKind.script.shelfTitle, "Script")
        XCTAssertEqual(QSKind.json.shelfTitle, "JSON")
        XCTAssertEqual(QSKind.url.shelfTitle, "Link")
        XCTAssertEqual(QSKind.image.shelfTitle, "Picture")
        XCTAssertEqual(QSKind.file.shelfTitle, "File")
        XCTAssertEqual(try QSClipboardItem(text: "#!/bin/zsh\necho hi").kind, .script)
        XCTAssertEqual(try QSClipboardItem(text: "{\"a\":1}").kind, .json)
        XCTAssertEqual(try QSClipboardItem(text: "https://example.com").kind, .url)
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a7S8AAAAASUVORK5CYII=")!
        XCTAssertEqual(try QSClipboardItem(image: png, captureID: "capture-1").kind, .image)
        XCTAssertEqual(try QSClipboardItem(image: png, captureID: "capture-1").captureID, "capture-1")
    }
    func testCaptureMarksKeepAScrollGroupApartFromTheLongImage() {
        XCTAssertEqual(QSCaptureMark.history(fileExtension: "png", captureKind: nil), .image)
        XCTAssertEqual(QSCaptureMark.history(fileExtension: "gif", captureKind: nil), .gif)
        XCTAssertEqual(QSCaptureMark.history(fileExtension: "png", captureKind: "scroll"), .longScroll)
        XCTAssertEqual(QSCaptureMark.history(fileExtension: "GIF", captureKind: "scroll"), .gif)
        XCTAssertEqual(QSCaptureMark.shelf(groupCount: 4, fileExtension: "png", captureKind: "scroll", isCapture: true), .scrollGroup(4))
        XCTAssertEqual(QSCaptureMark.shelf(groupCount: 1, fileExtension: "png", captureKind: "scroll", isCapture: true), .longScroll)
        XCTAssertEqual(QSCaptureMark.shelf(groupCount: 0, fileExtension: nil, captureKind: nil, isCapture: true), .image)
        XCTAssertNil(QSCaptureMark.shelf(groupCount: 0, fileExtension: nil, captureKind: nil, isCapture: false))
        XCTAssertEqual(QSCaptureMark.image.title, "Image")
        XCTAssertEqual(QSCaptureMark.gif.title, "GIF")
        XCTAssertEqual(QSCaptureMark.longScroll.title, "Long")
        XCTAssertEqual(QSCaptureMark.scrollGroup(3).title, "Scroll · 3")
        XCTAssertNotEqual(QSCaptureMark.longScroll.color, QSCaptureMark.scrollGroup(2).color)
        XCTAssertNotEqual(QSCaptureMark.image.color, QSCaptureMark.gif.color)
    }
    func testScrollKindSurvivesTheHistoryIndexAndOldRowsStayImages() throws {
        let id = UUID().uuidString
        let record = HistoryRecord(id: id, fileExtension: "png", timestamp: Date(timeIntervalSince1970: 10),
            pixelWidth: 800, pixelHeight: 4200, hasAnnotations: nil, lastEditedAt: nil, revision: nil, captureKind: "scroll")
        let decoded = try JSONDecoder().decode(HistoryRecord.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(decoded.captureKind, "scroll")
        let legacy = """
        {"id":"\(id)","fileExtension":"png","timestamp":0,"pixelWidth":10,"pixelHeight":10}
        """.data(using: .utf8)!
        XCTAssertNil(try JSONDecoder().decode(HistoryRecord.self, from: legacy).captureKind)
        let unknown = """
        {"id":"\(id)","fileExtension":"png","timestamp":0,"pixelWidth":10,"pixelHeight":10,"captureKind":"video"}
        """.data(using: .utf8)!
        XCTAssertNil(try JSONDecoder().decode(HistoryRecord.self, from: unknown).captureKind)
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
        XCTAssertNil(restored.first?.imageData)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(item.imageFile ?? "")), item.imageData)
        XCTAssertEqual(restored.first?.fileBytes, item.imageData?.count)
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
