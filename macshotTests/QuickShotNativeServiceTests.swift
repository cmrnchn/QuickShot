import Cocoa
import XCTest
final class QuickShotNativeServiceTests: XCTestCase {
    @MainActor func testImageClipboardContainsPNGAndTIFFNotFileURL() throws {
        let pb = NSPasteboard(name: .init("QSImageTest-" + UUID().uuidString))
        defer { pb.releaseGlobally() }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let c = QSCoordinator(directory: root, pasteboard: pb)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(ImageProbe.solidImage().tiffRepresentation)))
        let image = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        guard c.pasteboard === pb else { XCTFail("Clipboard writes must target the injected pasteboard"); return }
        c.copy(try QSClipboardItem(image: image))
        XCTAssertNotNil(pb.data(forType: .png)); XCTAssertNotNil(pb.data(forType: .tiff)); XCTAssertNil(pb.string(forType: .fileURL))
    }
    @MainActor func testUnavailableImagePreservesExistingClipboard() throws {
        let board = NSPasteboard(name: .init("QSUnavailableImage-" + UUID().uuidString))
        defer { board.releaseGlobally() }
        board.setString("keep this copy", forType: .string)
        let count = board.changeCount
        let coordinator = QSCoordinator(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), pasteboard: board)
        let data = try XCTUnwrap(ImageProbe.solidImage().tiffRepresentation)
        var item = try QSClipboardItem(image: data)
        item.imageData = nil
        XCTAssertFalse(coordinator.copy(item))
        XCTAssertEqual(board.changeCount, count)
        XCTAssertEqual(board.string(forType: .string), "keep this copy")
    }
    @MainActor func testTIFFIsNormalizedBeforePNGSave() throws {
        let tiff = try XCTUnwrap(ImageProbe.solidImage().tiffRepresentation)
        let item = try QSClipboardItem(image: tiff)
        XCTAssertEqual(Array(try XCTUnwrap(item.imageData).prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10])
    }
    @MainActor func testPlainCopyRemovesFormatting() throws {
        let pb = NSPasteboard(name: .init("QSTextTest-" + UUID().uuidString)); defer { pb.releaseGlobally() }
        let c = QSCoordinator(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), pasteboard: pb)
        guard c.pasteboard === pb else { XCTFail("Clipboard writes must target the injected pasteboard"); return }
        c.copy(try QSClipboardItem(text: "hello", richData: Data("{\\rtf1 hello}".utf8), htmlData: Data("<p>hello</p>".utf8)), plain: true)
        XCTAssertEqual(pb.string(forType: .string), "hello"); XCTAssertNil(pb.data(forType: .rtf)); XCTAssertNil(pb.data(forType: .html))
    }
    @MainActor func testFormattedCopyKeepsHTMLAndURLType() throws {
        let pb = NSPasteboard(name: .init("QSFormatTest-" + UUID().uuidString)); defer { pb.releaseGlobally() }
        let c = QSCoordinator(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), pasteboard: pb)
        let html = Data("<p>hello</p>".utf8)
        c.copy(try QSClipboardItem(text: "hello", htmlData: html))
        XCTAssertEqual(pb.string(forType: .string), "hello")
        XCTAssertEqual(pb.data(forType: .html), html)
        XCTAssertNil(pb.string(forType: .fileURL))
        c.copy(try QSClipboardItem(text: "https://example.com/notes"))
        XCTAssertEqual(pb.string(forType: .URL), "https://example.com/notes")
        XCTAssertNil(pb.string(forType: .fileURL))
    }
    @MainActor func testNewCopyKeepsActiveEditingSelection() async throws {
        let pb = NSPasteboard(name: .init("QSSelectionTest-" + UUID().uuidString)); defer { pb.releaseGlobally() }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); defer { try? FileManager.default.removeItem(at: root) }
        let c = QSCoordinator(directory: root, pasteboard: pb)
        let original = try QSClipboardItem(text: "#!/bin/zsh\necho editing")
        c.selected = original
        c.record(try QSClipboardItem(text: "new copied text"))
        await c.drain()
        XCTAssertEqual(c.selected?.id, original.id)
        XCTAssertEqual(c.items.first?.text, "new copied text")
    }
    @MainActor func testExcludedSourceAppDoesNotProduceHistoryItem() throws {
        let pb = NSPasteboard(name: .init("QSExcludeTest-" + UUID().uuidString)); defer { pb.releaseGlobally() }
        let app = NSRunningApplication.current
        let monitor = QSClipboardMonitor(pasteboard: pb, source: { app })
        monitor.excludedApps = [app.bundleIdentifier ?? ""]
        var received = false; monitor.onItem = { _ in received = true }
        pb.setString("excluded text", forType: .string); monitor.poll()
        XCTAssertFalse(received)
        monitor.excludedApps = []; pb.clearContents(); pb.setString("allowed text", forType: .string); monitor.poll()
        XCTAssertTrue(received)
    }
    @MainActor func testCommitDuringHashReadInvalidatesVerifiedOutput() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = DispatchQueue(label: "QSRevisionTest")
        let history = ScreenshotHistory(directory: root, writeQueue: writer)
        let image = ImageProbe.solidImage(width: 40, height: 30)
        let id = try XCTUnwrap(history.add(image: image))
        await history.waitUntilIdle()
        let original = try XCTUnwrap(history.entries.first)
        let originalURL = history.fileURL(for: original)
        writer.suspend()
        history.updateEntry(id: id, compositedImage: image, rawImage: nil, annotations: nil)
        let pending: HistoryEntry
        do { pending = try XCTUnwrap(history.entries.first) } catch { writer.resume(); throw error }
        let verifiedURL = history.fileURL(for: pending)
        writer.resume()
        XCTAssertEqual(pending.revision, original.revision, "Pending saves must not appear in committed entries")
        XCTAssertEqual(verifiedURL, originalURL)
        await history.waitUntilIdle()
        XCTAssertNotEqual(pending.revision, history.entries.first?.revision)
        XCTAssertNotEqual(verifiedURL, history.fileURL(for: pending))
        XCTAssertFalse(QSCoordinator.editableOutputUnchanged(pending, verifiedURL: verifiedURL, history: history))
    }
    @MainActor func testScrollSnapsAreStoredAsOneGroupWithoutAPasteboardWrite() async throws {
        let pb = NSPasteboard(name: .init("QSScrollGroup-" + UUID().uuidString))
        defer { pb.releaseGlobally() }
        let before = pb.changeCount
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let c = QSCoordinator(directory: root, pasteboard: pb)
        let top = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a7S8AAAAASUVORK5CYII=")!
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 8, bitsPerPixel: 32))
        rep.setColor(.systemBlue, atX: 0, y: 0)
        let bottom = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        c.recordScrollGroup(pngs: [top, bottom], groupID: "scroll-1")
        c.recordScrollGroup(pngs: [top, bottom], groupID: "scroll-1")
        c.recordScrollGroup(pngs: [top], groupID: "too-small")
        c.recordScrollGroup(pngs: [top, bottom], groupID: "scroll-2")
        await c.drain()
        let snaps = c.items.filter { $0.groupID == "scroll-1" }
        XCTAssertEqual(snaps.count, 2)
        XCTAssertEqual(c.items.filter { $0.groupID == "scroll-2" }.count, 2)
        XCTAssertEqual(snaps.map(\.source), ["QuickShot capture", "QuickShot capture"])
        XCTAssertGreaterThan(snaps[0].date, snaps[1].date)
        XCTAssertNil(snaps[0].captureID)
        XCTAssertEqual(pb.changeCount, before)
        XCTAssertTrue(c.items.allSatisfy { $0.groupID != "too-small" })
    }
}
