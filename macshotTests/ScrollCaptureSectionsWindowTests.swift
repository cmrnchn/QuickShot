import Cocoa
import XCTest

final class ScrollCaptureSectionsWindowTests: XCTestCase {

    func testANormalDisplayGetsThePreferredWindowCenteredInsideIt() {
        let visible = NSRect(x: 0, y: 92, width: 1920, height: 1113)
        let frame = ScrollCaptureSectionsController.fittedFrame(visibleFrame: visible)
        XCTAssertEqual(frame.size, NSSize(width: 600, height: 650))
        XCTAssertTrue(visible.contains(frame))
        XCTAssertEqual(frame.midX, visible.midX, accuracy: 0.5)
        XCTAssertEqual(frame.midY, visible.midY, accuracy: 0.5)
    }

    func testAShortDisplayShrinksTheWindowInsteadOfLettingItHangOff() {
        let visible = NSRect(x: 100, y: 40, width: 500, height: 400)
        let frame = ScrollCaptureSectionsController.fittedFrame(visibleFrame: visible)
        XCTAssertEqual(frame, visible)
    }

    func testClipColumnSitsOnTheRightWithEveryClipVisible() {
        let visible = NSRect(x: 0, y: 92, width: 1920, height: 1113)
        let aspects = [CGFloat](repeating: 860.0 / 2000.0, count: 3)
        let frames = ScrollCaptureSections.clipFrames(aspects: aspects, visibleFrame: visible)
        XCTAssertEqual(frames.count, 3)
        XCTAssertTrue(frames.allSatisfy { abs($0.maxX - (visible.maxX - 16)) < 0.5 })
        XCTAssertGreaterThan(frames[0].minY, frames[1].minY)
        XCTAssertGreaterThan(frames[1].minY, frames[2].minY)
        for frame in frames {
            XCTAssertTrue(visible.contains(frame))
            XCTAssertGreaterThan(frame.width, 1)
            XCTAssertGreaterThan(frame.height, 1)
        }
        XCTAssertTrue(frames[0].intersection(frames[1]).isNull)
        XCTAssertTrue(frames[1].intersection(frames[2]).isNull)
    }

    func testATallStackShrinksInsteadOfLeavingTheScreen() {
        let visible = NSRect(x: 0, y: 92, width: 1920, height: 1113)
        let frames = ScrollCaptureSections.clipFrames(aspects: Array(repeating: 0.4, count: 24), visibleFrame: visible)
        XCTAssertEqual(frames.count, 24)
        XCTAssertTrue(frames.allSatisfy { visible.contains($0) && $0.height > 1 })
        XCTAssertGreaterThan(frames.first?.minY ?? 0, frames.last?.minY ?? 0)
    }

    func testSectionPixelsAreNotUsedAsPoints() {
        let size = ScrollCaptureSectionsController.previewPointSize(pixelWidth: 860, pixelHeight: 2000, scale: 2)
        XCTAssertEqual(size, NSSize(width: 430, height: 1000))
        XCTAssertLessThan(size.height, 1243, "a retina section must be shorter than the screen in points")
    }
}
