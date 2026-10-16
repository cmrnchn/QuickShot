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
}
