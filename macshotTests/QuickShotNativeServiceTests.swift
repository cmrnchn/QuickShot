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
    @MainActor func testTIFFIsNormalizedBeforePNGSave() throws {
        let tiff = try XCTUnwrap(ImageProbe.solidImage().tiffRepresentation)
        let item = try QSClipboardItem(image: tiff)
        XCTAssertEqual(Array(try XCTUnwrap(item.imageData).prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10])
    }
    @MainActor func testPlainCopyRemovesFormatting() throws {
        let pb = NSPasteboard(name: .init("QSTextTest-" + UUID().uuidString)); defer { pb.releaseGlobally() }
        let c = QSCoordinator(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), pasteboard: pb)
        guard c.pasteboard === pb else { XCTFail("Clipboard writes must target the injected pasteboard"); return }
        c.copy(try QSClipboardItem(text: "hello", richData: Data("{\\rtf1 hello}".utf8)), plain: true)
        XCTAssertEqual(pb.string(forType: .string), "hello"); XCTAssertNil(pb.data(forType: .rtf))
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
}
