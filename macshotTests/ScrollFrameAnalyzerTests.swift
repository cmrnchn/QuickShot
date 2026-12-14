import Cocoa
import XCTest

/// Scroll capture decides where a frozen header ends and where the scrollbar
/// starts by comparing consecutive frames. Get either wrong and the stitched
/// image repeats a header band or drags the scrollbar into the match.
final class ScrollFrameAnalyzerTests: XCTestCase {

    private let layouts: [(CGImageAlphaInfo, CGBitmapInfo, [Int])] = [
        (.premultipliedFirst, .byteOrder32Little, [2, 1, 0]), // BGRA
        (.premultipliedFirst, .byteOrder32Big, [1, 2, 3]),    // ARGB
        (.premultipliedLast, .byteOrder32Little, [3, 2, 1]),  // ABGR
        (.premultipliedLast, .byteOrder32Big, [0, 1, 2]),     // RGBA
        (.noneSkipFirst, .byteOrder32Big, [1, 2, 3]),
        (.noneSkipLast, .byteOrder32Little, [3, 2, 1]),
        (.premultipliedFirst, .byteOrderDefault, [1, 2, 3]),
        (.premultipliedLast, .byteOrderDefault, [0, 1, 2]),
    ]

    private func layoutFrame(_ layout: (CGImageAlphaInfo, CGBitmapInfo, [Int]), unused: UInt8 = 255,
                             pixel: (Int, Int) -> [UInt8]) throws -> CGImage {
        let width = 80, height = 40, stride = width * 4 + 16
        var bytes = [UInt8](repeating: unused, count: stride * height)
        for y in 0..<height {
            for x in 0..<width {
                let rgb = pixel(x, y)
                for component in 0..<3 { bytes[y * stride + x * 4 + layout.2[component]] = rgb[component] }
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: stride, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: layout.0.rawValue | layout.1.rawValue), provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    /// A deterministic asymmetric texture gives Vision unique landmarks in both
    /// axes, while keeping every fixture independent of screen scale/permissions.
    private func texturedPage(width: Int, height: Int, alpha: UInt8 = 255) throws -> CGImage {
        try makeFrame(width: width, height: height, alpha: alpha) { x, y in
            var value = UInt64(x + y * width + 1) &* 0x9E3779B97F4A7C15
            value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
            value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
            value ^= value >> 31
            return (UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value >> 16))
        }
    }

    func testProductionRegistrationAndMergePreserveFirstLastAndEverySeamRow() throws {
        let page = try texturedPage(width: 256, height: 250)
        func viewport(_ y: Int) throws -> CGImage {
            try XCTUnwrap(page.cropping(to: CGRect(x: 0, y: y, width: 256, height: 160)))
        }
        var reference = try viewport(0)
        var merged = reference
        var previousY = 0
        // The final 3px shift is deliberately below the former 10% cutoff.
        for y in [43, 87, 90] {
            let current = try viewport(y)
            let shift = try XCTUnwrap(ScrollFrameAnalyzer.registeredVerticalShift(current: current, previous: reference))
            XCTAssertEqual(shift, CGFloat(y - previousY), accuracy: 0.5)
            merged = try XCTUnwrap(ScrollFrameAnalyzer.appendedImage(existing: merged, current: current, offsetPx: Int(shift.rounded())))
            let expected = try XCTUnwrap(page.cropping(to: CGRect(x: 0, y: 0, width: 256, height: 160 + y)))
            XCTAssertEqual(merged.height, expected.height)
            XCTAssertTrue(ScrollFrameAnalyzer.pixelsEqual(current: merged, previous: expected), "Missing or duplicated row after viewport y=\(y)")
            reference = current
            previousY = y
        }
        XCTAssertTrue(ScrollFrameAnalyzer.pixelsEqual(current: merged, previous: page))
    }

    /// A settings list repeats "Matcher" / "Timeout". Registration often reports
    /// one row of movement. The stitch has to follow the values, or those rows
    /// are painted twice, a few pixels apart.
    func testRepeatedLabelsDoNotWinOverTheRealScroll() throws {
        let width = 80, height = 90, rowHeight = 10, shift = 30
        func frame(scroll: Int) throws -> CGImage {
            try makeFrame(width: width, height: height) { x, y in
                if y < 8 { return (16, 16, 18) }
                let content = y + scroll
                if x < 28 { return (content / rowHeight).isMultiple(of: 2) ? (90, 40, 40) : (40, 70, 90) }
                return (UInt8((content * 13) % 200 + 20), UInt8((content * 7) % 180 + 30), UInt8(x))
            }
        }
        let previous = try frame(scroll: 0)
        let current = try frame(scroll: shift)
        let wrongHint: CGFloat = CGFloat(rowHeight)
        XCTAssertGreaterThan(try XCTUnwrap(ScrollFrameAnalyzer.verticalOverlapCost(
            current: current, previous: previous, offset: rowHeight)), 24)
        XCTAssertLessThanOrEqual(try XCTUnwrap(ScrollFrameAnalyzer.verticalOverlapCost(
            current: current, previous: previous, offset: shift)), 24)
        XCTAssertEqual(ScrollFrameAnalyzer.bestVerticalOffset(
            current: current, previous: previous, hint: wrongHint), shift)
        XCTAssertEqual(ScrollFrameAnalyzer.bestVerticalOffset(
            current: current, previous: previous, hint: CGFloat(shift)), shift)
    }

    /// Cash App-style rows: almost the whole frame is one dark fill, and the
    /// amount is a thin column. Averaging the fill made a one-row mistake look
    /// close enough, and the stitch then skipped the rows in between.
    func testDarkListAmountColumnRejectsTheRowPitch() throws {
        let width = 80, height = 90, rowHeight = 10, shift = 30
        func frame(scroll: Int) throws -> CGImage {
            try makeFrame(width: width, height: height) { x, y in
                if x == 72 {
                    let row = y + scroll
                    return (UInt8((row * 13) % 180 + 60), 230, 210)
                }
                return (8, 10, 14)
            }
        }
        let previous = try frame(scroll: 0)
        let current = try frame(scroll: shift)
        XCTAssertGreaterThan(try XCTUnwrap(ScrollFrameAnalyzer.verticalOverlapCost(
            current: current, previous: previous, offset: rowHeight)), 24)
        XCTAssertLessThanOrEqual(try XCTUnwrap(ScrollFrameAnalyzer.verticalOverlapCost(
            current: current, previous: previous, offset: shift)), 24)
        XCTAssertEqual(ScrollFrameAnalyzer.bestVerticalOffset(
            current: current, previous: previous, hint: CGFloat(rowHeight)), shift)
    }

    /// A pinned header must not be painted over the rows that scrolled out
    /// from under it. Those rows used to vanish at every seam.
    func testStickyHeaderDoesNotEraseTheRowsThatScrolledOff() throws {
        let viewport = 80, header = 16, shift = 24
        func frame(scroll: Int) throws -> CGImage {
            try makeFrame(width: 40, height: viewport) { _, y in
                if y < header { return (12, 18, 24) }
                let row = y + scroll
                return (UInt8(row % 251), UInt8((row * 3) % 251), UInt8(row % 200))
            }
        }
        let first = try frame(scroll: 0)
        let second = try frame(scroll: shift)
        let once = try XCTUnwrap(ScrollFrameAnalyzer.appendedImage(existing: first, current: second, offsetPx: shift))
        XCTAssertEqual(once.height, viewport + shift)
        let third = try frame(scroll: shift * 2)
        let twice = try XCTUnwrap(ScrollFrameAnalyzer.appendedImage(existing: once, current: third, offsetPx: shift))
        let expected = try makeFrame(width: 40, height: viewport + shift * 2) { _, y in
            if y < header { return (12, 18, 24) }
            return (UInt8(y % 251), UInt8((y * 3) % 251), UInt8(y % 200))
        }
        XCTAssertTrue(ScrollFrameAnalyzer.pixelsEqual(current: twice, previous: expected),
                      "rows that scrolled out from under the header are missing")
    }

    func testTranslucentSeamIsNotStackedDarker() throws {
        let page = try texturedPage(width: 64, height: 90, alpha: 140)
        let previous = try XCTUnwrap(page.cropping(to: CGRect(x: 0, y: 0, width: 64, height: 60)))
        let current = try XCTUnwrap(page.cropping(to: CGRect(x: 0, y: 18, width: 64, height: 60)))
        let merged = try XCTUnwrap(ScrollFrameAnalyzer.appendedImage(existing: previous, current: current, offsetPx: 18))
        let expected = try XCTUnwrap(page.cropping(to: CGRect(x: 0, y: 0, width: 64, height: 78)))
        XCTAssertTrue(ScrollFrameAnalyzer.pixelsEqual(current: merged, previous: expected),
                      "translucent rows must be copied once, not composited onto the previous frame")
    }

    func testMergeRejectsInvalidGeometryWithoutReturningPartialImage() throws {
        let page = try texturedPage(width: 128, height: 100)
        let first = try XCTUnwrap(page.cropping(to: CGRect(x: 0, y: 0, width: 128, height: 80)))
        let current = try XCTUnwrap(page.cropping(to: CGRect(x: 0, y: 20, width: 128, height: 80)))
        let wrongWidth = try XCTUnwrap(current.cropping(to: CGRect(x: 0, y: 0, width: 127, height: 80)))
        XCTAssertNil(ScrollFrameAnalyzer.appendedImage(existing: first, current: wrongWidth, offsetPx: 20))
        for invalidShift in [-1, 0, 80, 100] {
            XCTAssertNil(ScrollFrameAnalyzer.appendedImage(existing: first, current: current, offsetPx: invalidShift))
        }
        let result = try XCTUnwrap(ScrollFrameAnalyzer.appendedImage(existing: first, current: current, offsetPx: 20))
        XCTAssertTrue(ScrollFrameAnalyzer.pixelsEqual(current: result, previous: page))
    }

    func testPixelSettlementBenchmarkAgainstTIFFEncoding() throws {
        let a = try texturedPage(width: 1200, height: 900)
        let b = try texturedPage(width: 1200, height: 900)
        func pixelComparison() -> Bool { ScrollFrameAnalyzer.pixelsEqual(current: a, previous: b) }
        func tiffComparison() -> Bool {
            guard let first = NSBitmapImageRep(cgImage: a).tiffRepresentation,
                  let second = NSBitmapImageRep(cgImage: b).tiffRepresentation else { return false }
            return first == second
        }
        XCTAssertTrue(pixelComparison())
        XCTAssertTrue(tiffComparison())
        var directTimes = [Double](), tiffTimes = [Double]()
        for _ in 0..<5 {
            var start = ProcessInfo.processInfo.systemUptime
            XCTAssertTrue(pixelComparison())
            directTimes.append(ProcessInfo.processInfo.systemUptime - start)
            start = ProcessInfo.processInfo.systemUptime
            XCTAssertTrue(tiffComparison())
            tiffTimes.append(ProcessInfo.processInfo.systemUptime - start)
        }
        print("Scroll settlement benchmark 1200x900 median: direct=\(directTimes.sorted()[2] * 1000)ms TIFF=\(tiffTimes.sorted()[2] * 1000)ms (comparison only)")
    }

    func testSettlementComparesVisiblePixelsAcrossLayouts() throws {
        let reference = try layoutFrame(layouts[0]) { x, y in [UInt8(x), UInt8(y), 120] }
        for layout in layouts {
            let equal = try layoutFrame(layout) { x, y in [UInt8(x), UInt8(y), 120] }
            XCTAssertTrue(ScrollFrameAnalyzer.pixelsEqual(current: equal, previous: reference))
            let changed = try layoutFrame(layout) { x, y in [UInt8(x), UInt8(y), x == 79 && y == 39 ? 121 : 120] }
            XCTAssertFalse(ScrollFrameAnalyzer.pixelsEqual(current: changed, previous: reference))
        }
    }

    func testSettlementIgnoresUnusedBytes() throws {
        for layout in layouts where layout.0 == .noneSkipFirst || layout.0 == .noneSkipLast {
            let a = try layoutFrame(layout, unused: 0) { _, _ in [40, 80, 120] }
            let b = try layoutFrame(layout, unused: 255) { _, _ in [40, 80, 120] }
            XCTAssertTrue(ScrollFrameAnalyzer.pixelsEqual(current: a, previous: b))
        }
    }

    func testMatchingColoursCompareAcrossAllSupportedByteLayouts() throws {
        let reference = try layoutFrame(layouts[0]) { _, _ in [40, 80, 120] }
        for layout in layouts {
            let image = try layoutFrame(layout) { _, _ in [40, 80, 120] }
            let colour = try XCTUnwrap(NSBitmapImageRep(cgImage: image).colorAt(x: 0, y: 0)?.usingColorSpace(.deviceRGB))
            XCTAssertEqual(colour.redComponent, 40.0 / 255, accuracy: 0.01)
            XCTAssertEqual(colour.blueComponent, 120.0 / 255, accuracy: 0.01)
            XCTAssertEqual(ScrollFrameAnalyzer.frozenTopRows(current: image, previous: reference, rightMarginPx: 0), 40)
            XCTAssertEqual(ScrollFrameAnalyzer.scrollbarWidth(current: image, previous: reference), 0)
        }
    }

    func testEachColourChannelParticipatesInHeaderAndScrollbarDetection() throws {
        for layout in layouts {
            let before = try layoutFrame(layout) { _, _ in [40, 80, 120] }
            for channel in 0..<3 {
                let after = try layoutFrame(layout) { x, y in
                    var rgb: [UInt8] = [40, 80, 120]
                    if y >= 12 || x >= 74 { rgb[channel] = 240 }
                    return rgb
                }
                XCTAssertEqual(ScrollFrameAnalyzer.frozenTopRows(current: after, previous: before, rightMarginPx: 6), 12)
                // Use a scrollbar-only change so page content cannot obscure its inner edge.
                let scrollbar = try layoutFrame(layout) { x, _ in
                    var rgb: [UInt8] = [40, 80, 120]
                    if x >= 74 { rgb[channel] = 240 }
                    return rgb
                }
                XCTAssertEqual(ScrollFrameAnalyzer.scrollbarWidth(current: scrollbar, previous: before), 6)
            }
        }
    }

    func testUnusedPixelByteDoesNotLookLikeScrolling() throws {
        for layout in layouts where layout.0 == .noneSkipFirst || layout.0 == .noneSkipLast {
            let before = try layoutFrame(layout, unused: 0) { _, _ in [40, 80, 120] }
            let after = try layoutFrame(layout, unused: 255) { _, _ in [40, 80, 120] }
            XCTAssertEqual(ScrollFrameAnalyzer.frozenTopRows(current: after, previous: before, rightMarginPx: 0), 40)
            XCTAssertEqual(ScrollFrameAnalyzer.scrollbarWidth(current: after, previous: before), 0)
        }
    }

    /// A playing video sits beside a scrolling page. The video pixels never
    /// line up, but the page does, so the stitch keeps every new row.
    func testPlayingVideoBesideThePageDoesNotShortenTheStitch() throws {
        let width = 120, viewport = 90, shift = 30
        func frame(scroll: Int, seed: Int) throws -> CGImage {
            try makeFrame(width: width, height: viewport) { x, y in
                if x >= 72 {
                    let n = UInt64(x * 131 + y * 17 + seed * 977)
                    return (UInt8(40 + n % 180), UInt8(30 + (n / 7) % 190), UInt8(50 + (n / 13) % 170))
                }
                let content = y + scroll
                return (UInt8((content * 13) % 200 + 20), UInt8((content * 7) % 180 + 30), UInt8((x &* 3) % 200))
            }
        }
        var merged = try frame(scroll: 0, seed: 1)
        var previous = merged
        for step in 1...3 {
            let current = try frame(scroll: shift * step, seed: step + 3)
            XCTAssertEqual(ScrollFrameAnalyzer.bestVerticalOffset(current: current, previous: previous, hint: 0), shift,
                           "video frame \(step) hid the scroll")
            XCTAssertEqual(ScrollFrameAnalyzer.bestVerticalOffset(current: current, previous: previous, hint: 10), shift)
            merged = try XCTUnwrap(ScrollFrameAnalyzer.appendedImage(existing: merged, current: current, offsetPx: shift))
            previous = current
        }
        XCTAssertEqual(merged.height, viewport + shift * 3)
        let expected = try makeFrame(width: width, height: viewport + shift * 3) { x, y in
            let content = y
            return (UInt8((content * 13) % 200 + 20), UInt8((content * 7) % 180 + 30), UInt8((x &* 3) % 200))
        }
        let mergedFrame = try XCTUnwrap(ScrollFrameAnalyzer.frame(for: merged))
        let expectedFrame = try XCTUnwrap(ScrollFrameAnalyzer.frame(for: expected))
        var mismatch: String?
        let rows = min(mergedFrame.height, expectedFrame.height)
        for y in 0..<rows where mismatch == nil {
            for x in [0, 20, 60] {
                guard let left = mergedFrame.offset(x: x, y: y), let right = expectedFrame.offset(x: x, y: y) else { continue }
                let mergedRed = Int(mergedFrame.bytes[left + mergedFrame.redOffset])
                let expectedRed = Int(expectedFrame.bytes[right + expectedFrame.redOffset])
                if mergedRed != expectedRed {
                    mismatch = "row \(y) column \(x) is \(mergedRed), the page row is \(expectedRed)"
                    break
                }
            }
        }
        XCTAssertNil(mismatch, "stable rows beside the video were dropped or repeated")
    }

    /// One full-height GIF column used to be the strongest sample on every
    /// row, so the real scroll was rejected and the capture stopped.
    func testFullHeightGIFColumnDoesNotHideTheScroll() throws {
        let shift = 30
        func frame(scroll: Int, seed: Int) throws -> CGImage {
            try makeFrame(width: 120, height: 90) { x, y in
                if x == 40 {
                    return (UInt8((seed * 40 + y * 3) % 200 + 20), UInt8((seed * 17) % 180 + 40), 220)
                }
                let content = y + scroll
                return (UInt8((content * 13) % 200 + 20), UInt8((content * 7) % 180 + 30), UInt8(x % 200))
            }
        }
        let previous = try frame(scroll: 0, seed: 2)
        let current = try frame(scroll: shift, seed: 9)
        XCTAssertEqual(ScrollFrameAnalyzer.bestVerticalOffset(current: current, previous: previous, hint: CGFloat(shift / 3)), shift)
        XCTAssertLessThanOrEqual(try XCTUnwrap(ScrollFrameAnalyzer.verticalOverlapCost(
            current: current, previous: previous, offset: shift)), 24)
    }

    /// The whole viewport is a playing video. There is no page to follow, so
    /// the measurement refuses a distance instead of stitching a few noise rows.
    func testFrameThatIsOnlyVideoHasNoScrollDistance() throws {
        func noise(_ seed: Int) throws -> CGImage {
            try makeFrame(width: 80, height: 90) { x, y in
                let n = UInt64(x * 97 + y * 53 + seed * 811)
                return (UInt8(n % 256), UInt8((n / 3) % 256), UInt8((n / 11) % 256))
            }
        }
        let previous = try noise(1)
        let current = try noise(2)
        XCTAssertNil(ScrollFrameAnalyzer.bestVerticalOffset(current: current, previous: previous, hint: 12))
        XCTAssertNil(ScrollFrameAnalyzer.verticalOverlapCost(current: current, previous: previous, offset: 12))
    }

    /// Compression and a blinking caret wobble a pixel or two. That stays
    /// inside the match tolerance and must not end the scroll.
    func testMildFrameNoiseStillMeasuresTheScroll() throws {
        let shift = 28
        func frame(scroll: Int) throws -> CGImage {
            try makeFrame(width: 80, height: 100) { x, y in
                let content = y + scroll
                let wobble = UInt8((x + y + scroll) % 2)
                return (UInt8((content * 13) % 180 + 20 + Int(wobble)), UInt8((content * 5) % 160 + 30), UInt8(40 + x % 50))
            }
        }
        let previous = try frame(scroll: 0)
        let current = try frame(scroll: shift)
        XCTAssertEqual(ScrollFrameAnalyzer.bestVerticalOffset(current: current, previous: previous, hint: 0), shift)
    }

    func testWideRightEdgeMotionIsNotTreatedAsAScrollbar() throws {
        XCTAssertEqual(ScrollFrameAnalyzer.trailingMargin(forScrollbarWidth: 14), 18)
        XCTAssertEqual(ScrollFrameAnalyzer.trailingMargin(forScrollbarWidth: 0), 0)
        XCTAssertEqual(ScrollFrameAnalyzer.trailingMargin(forScrollbarWidth: 2), 0)
        XCTAssertEqual(ScrollFrameAnalyzer.trailingMargin(forScrollbarWidth: 41), 0)
        XCTAssertEqual(ScrollFrameAnalyzer.trailingMargin(forScrollbarWidth: 80), 0)
        func frame(seed: Int) throws -> CGImage {
            try makeFrame(width: 400, height: 80) { x, y in
                if x >= 320 {
                    let n = UInt64(x * 19 + y * 23 + seed * 101)
                    return (UInt8(n % 220 + 10), UInt8((n / 5) % 200 + 20), UInt8((n / 9) % 180 + 30))
                }
                return (UInt8(20 + y), UInt8(30 + x % 40), 80)
            }
        }
        let width = try XCTUnwrap(ScrollFrameAnalyzer.scrollbarWidth(current: frame(seed: 2), previous: frame(seed: 1)))
        XCTAssertGreaterThan(width, 40)
        XCTAssertEqual(ScrollFrameAnalyzer.trailingMargin(forScrollbarWidth: width), 0)
    }

    // MARK: - Fixtures

    /// Builds an image with an explicit row stride. `rowPadding` extra bytes per
    /// row reproduce what the window server does when it aligns rows — the case
    /// that used to be mis-addressed.
    private func makeFrame(width: Int, height: Int, rowPadding: Int = 0, alpha: UInt8 = 255,
                           pixel: (_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8)) throws -> CGImage {
        let bytesPerRow = width * 4 + rowPadding
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * height)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = pixel(x, y)
                let offset = y * bytesPerRow + x * 4
                bytes[offset] = UInt8(Int(b) * Int(alpha) / 255)
                bytes[offset + 1] = UInt8(Int(g) * Int(alpha) / 255)
                bytes[offset + 2] = UInt8(Int(r) * Int(alpha) / 255)
                bytes[offset + 3] = alpha
            }
            // Fill the padding with noise: reading it by mistake must be visible.
            for pad in 0..<rowPadding {
                bytes[y * bytesPerRow + width * 4 + pad] = UInt8((y * 31 + pad * 17) % 256)
            }
        }
        let data = try XCTUnwrap(CFDataCreate(nil, bytes, bytes.count))
        let provider = try XCTUnwrap(CGDataProvider(data: data))
        return try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                                     | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    /// A page with a fixed header of `headerRows` rows and content that scrolls
    /// by `scrollOffset` rows.
    private func makePage(width: Int = 80, height: Int = 60, headerRows: Int,
                          scrollOffset: Int, rowPadding: Int = 0,
                          scrollbarWidth: Int = 0) throws -> CGImage {
        try makeFrame(width: width, height: height, rowPadding: rowPadding) { x, y in
            if scrollbarWidth > 0 && x >= width - scrollbarWidth {
                // The scrollbar thumb moves with the scroll position.
                let thumbTop = 10 + scrollOffset
                return (y >= thumbTop && y < thumbTop + 15) ? (40, 40, 40) : (230, 230, 230)
            }
            if y < headerRows { return (10, 20, 30) }  // frozen header
            // Content: a horizontal stripe pattern that moves with the scroll.
            let contentRow = y + scrollOffset
            let value = UInt8((contentRow * 37) % 256)
            return (value, UInt8((contentRow * 11) % 256), UInt8((x * 5) % 256))
        }
    }

    // MARK: - Frame validation

    func testRegistrationShiftNeedsFiniteOverlappingFrames() {
        for shift: CGFloat in [.nan, .infinity, -.infinity, 800, -800, 1e18] {
            XCTAssertNil(ScrollFrameAnalyzer.validatedVerticalShift(shift, frameHeight: 800))
        }
        XCTAssertNil(ScrollFrameAnalyzer.validatedVerticalShift(10, frameHeight: 0))
        XCTAssertEqual(ScrollFrameAnalyzer.validatedVerticalShift(120.5, frameHeight: 800), 120.5)
        XCTAssertEqual(ScrollFrameAnalyzer.validatedVerticalShift(-120.5, frameHeight: 800), -120.5)
        XCTAssertEqual(ScrollFrameAnalyzer.validatedVerticalShift(0, frameHeight: 800), 0)
    }

    func testFrameRejectsUnsupportedPixelFormats() throws {
        let gray = try XCTUnwrap(CGContext(
            data: nil, width: 10, height: 10, bitsPerComponent: 8, bytesPerRow: 10,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage())
        XCTAssertNil(ScrollFrameAnalyzer.frame(for: gray),
                     "an 8-bit grayscale buffer must be refused, not indexed as if it were BGRA")
    }

    func testFrameAcceptsAPaddedThirtyTwoBitImage() throws {
        let image = try makePage(headerRows: 0, scrollOffset: 0, rowPadding: 28)
        let frame = try XCTUnwrap(ScrollFrameAnalyzer.frame(for: image))
        XCTAssertEqual(frame.bytesPerRow, 80 * 4 + 28, "the analyzer must use the image's own stride")
    }

    func testOffsetsOutsideTheImageAreRefused() throws {
        let frame = try XCTUnwrap(ScrollFrameAnalyzer.frame(for: try makePage(headerRows: 0, scrollOffset: 0)))
        XCTAssertNil(frame.offset(x: -1, y: 0))
        XCTAssertNil(frame.offset(x: 0, y: -1))
        XCTAssertNil(frame.offset(x: frame.width, y: 0))
        XCTAssertNil(frame.offset(x: 0, y: frame.height))
        XCTAssertNotNil(frame.offset(x: frame.width - 1, y: frame.height - 1))
    }

    // MARK: - Frozen header

    func testHeaderIsFoundWhereTheContentStartsMoving() throws {
        let before = try makePage(headerRows: 18, scrollOffset: 0)
        let after = try makePage(headerRows: 18, scrollOffset: 12)
        XCTAssertEqual(ScrollFrameAnalyzer.frozenTopRows(current: after, previous: before, rightMarginPx: 0), 18)
    }

    func testHeaderDetectionIsUnaffectedByRowPadding() throws {
        // The old code derived the stride as width*4, so every row after the
        // first was read from the wrong offset once the rows were padded.
        let before = try makePage(headerRows: 18, scrollOffset: 0, rowPadding: 44)
        let after = try makePage(headerRows: 18, scrollOffset: 12, rowPadding: 44)
        XCTAssertEqual(ScrollFrameAnalyzer.frozenTopRows(current: after, previous: before, rightMarginPx: 0), 18,
                       "padded rows must give the same answer as unpadded ones")
    }

    func testAPageWithoutAHeaderReportsZeroFrozenRows() throws {
        let before = try makePage(headerRows: 0, scrollOffset: 0)
        let after = try makePage(headerRows: 0, scrollOffset: 9)
        XCTAssertEqual(ScrollFrameAnalyzer.frozenTopRows(current: after, previous: before, rightMarginPx: 0), 0)
    }

    func testIdenticalFramesReportEveryRowFrozen() throws {
        let frame = try makePage(headerRows: 10, scrollOffset: 0)
        XCTAssertEqual(ScrollFrameAnalyzer.frozenTopRows(current: frame, previous: frame, rightMarginPx: 0), 60,
                       "a pair that didn't scroll says nothing about a header")
    }

    func testTheScrollbarIsExcludedFromHeaderDetection() throws {
        // With the scrollbar included, its moving thumb makes the very first row
        // look changed and the header is missed.
        let before = try makePage(headerRows: 20, scrollOffset: 0, scrollbarWidth: 6)
        let after = try makePage(headerRows: 20, scrollOffset: 14, scrollbarWidth: 6)
        XCTAssertEqual(ScrollFrameAnalyzer.frozenTopRows(current: after, previous: before, rightMarginPx: 10), 20)
    }

    func testMismatchedFrameSizesAreRefusedRatherThanGuessed() throws {
        let small = try makePage(width: 40, height: 30, headerRows: 5, scrollOffset: 0)
        let large = try makePage(width: 80, height: 60, headerRows: 5, scrollOffset: 5)
        XCTAssertNil(ScrollFrameAnalyzer.frozenTopRows(current: large, previous: small, rightMarginPx: 0))
        XCTAssertNil(ScrollFrameAnalyzer.scrollbarWidth(current: large, previous: small))
    }

    func testAMarginWiderThanTheFrameStillComparesSomething() throws {
        let before = try makePage(headerRows: 15, scrollOffset: 0)
        let after = try makePage(headerRows: 15, scrollOffset: 10)
        let rows = ScrollFrameAnalyzer.frozenTopRows(current: after, previous: before, rightMarginPx: 9999)
        XCTAssertNotNil(rows, "an absurd margin must not divide the scan down to nothing")
    }

    // MARK: - Scrollbar

    func testScrollbarWidthMatchesTheMovingStrip() throws {
        let before = try makePage(headerRows: 0, scrollOffset: 0, scrollbarWidth: 8)
        let after = try makePage(headerRows: 0, scrollOffset: 20, scrollbarWidth: 8)
        let width = try XCTUnwrap(ScrollFrameAnalyzer.scrollbarWidth(current: after, previous: before))
        XCTAssertEqual(width, 8, accuracy: 2, "detected strip should track the scrollbar's real width")
    }

    func testScrollbarDetectionIsUnaffectedByRowPadding() throws {
        let before = try makePage(headerRows: 0, scrollOffset: 0, rowPadding: 12, scrollbarWidth: 8)
        let after = try makePage(headerRows: 0, scrollOffset: 20, rowPadding: 12, scrollbarWidth: 8)
        let width = try XCTUnwrap(ScrollFrameAnalyzer.scrollbarWidth(current: after, previous: before))
        XCTAssertEqual(width, 8, accuracy: 2)
    }

    func testNoScrollbarMeansZeroWidth() throws {
        // Content changes, but the right edge is part of that content and
        // changes too — so there is no *separate* static-then-moving strip.
        let before = try makeFrame(width: 80, height: 60) { _, _ in (100, 100, 100) }
        let after = try makeFrame(width: 80, height: 60) { _, _ in (100, 100, 100) }
        XCTAssertEqual(ScrollFrameAnalyzer.scrollbarWidth(current: after, previous: before), 0,
                       "two identical frames have no moving strip")
    }

    func testTinyFramesDoNotCrashTheScan() throws {
        for size in [1, 2, 3, 5] {
            let before = try makeFrame(width: size, height: size) { x, _ in (UInt8(x * 10), 0, 0) }
            let after = try makeFrame(width: size, height: size) { x, _ in (UInt8(x * 20), 0, 0) }
            XCTAssertNotNil(ScrollFrameAnalyzer.scrollbarWidth(current: after, previous: before),
                            "a \(size)x\(size) frame must still be comparable")
            XCTAssertNotNil(ScrollFrameAnalyzer.frozenTopRows(current: after, previous: before, rightMarginPx: 0))
        }
    }

    func testOnePixelFrameIsHandled() throws {
        let a = try makeFrame(width: 1, height: 1) { _, _ in (0, 0, 0) }
        let b = try makeFrame(width: 1, height: 1) { _, _ in (255, 255, 255) }
        XCTAssertEqual(ScrollFrameAnalyzer.scrollbarWidth(current: a, previous: b), 0)
        XCTAssertEqual(ScrollFrameAnalyzer.frozenTopRows(current: a, previous: b, rightMarginPx: 0), 0)
    }

    // MARK: - Noise tolerance

    func testSubtleNoiseIsNotMistakenForContentChange() throws {
        // Antialiasing and compression move a channel by a point or two; that
        // must not read as "this row scrolled".
        let before = try makePage(headerRows: 25, scrollOffset: 0)
        let after = try makeFrame(width: 80, height: 60) { x, y in
            if y < 25 { return (10, 21, 30) }  // header, off by one
            let contentRow = y + 12
            return (UInt8((contentRow * 37) % 256), UInt8((contentRow * 11) % 256), UInt8((x * 5) % 256))
        }
        XCTAssertEqual(ScrollFrameAnalyzer.frozenTopRows(current: after, previous: before, rightMarginPx: 0), 25)
    }

    func testAutoScrollStepStaysInsideTheOverlap() {
        XCTAssertEqual(ScrollAutoScroll.stepPoints(viewportPoints: 1000, speed: 1), 220)
        XCTAssertEqual(ScrollAutoScroll.stepPoints(viewportPoints: 1000, speed: 2), 300)
        XCTAssertEqual(ScrollAutoScroll.stepPoints(viewportPoints: 1000, speed: 3), 360)
        XCTAssertEqual(ScrollAutoScroll.stepPoints(viewportPoints: 1000, speed: 4), 420)
        let step = ScrollAutoScroll.stepPoints(viewportPoints: 800, speed: 4)
        XCTAssertLessThanOrEqual(step, 800 * 0.45)
        XCTAssertEqual(ScrollAutoScroll.stepPoints(viewportPoints: 0, speed: 2), 1)
    }

    func testALostStitchDoesNotScrollAgain() {
        XCTAssertTrue(ScrollAutoScroll.stopsWithoutAnotherScroll(first: .lost, retried: .lost))
        XCTAssertFalse(ScrollAutoScroll.stopsWithoutAnotherScroll(first: .lost, retried: .unmoved))
        XCTAssertFalse(ScrollAutoScroll.stopsWithoutAnotherScroll(first: .lost, retried: .stitched))
        XCTAssertFalse(ScrollAutoScroll.stopsWithoutAnotherScroll(first: .unmoved, retried: .unmoved))
        XCTAssertFalse(ScrollAutoScroll.stopsWithoutAnotherScroll(first: .stitched, retried: .lost))
    }
}
