import CoreGraphics
import Foundation
import Vision

/// Pixel comparisons used by scroll capture to work out what is scrolling and
/// what isn't: the scrollbar strip down the right edge, and any frozen header
/// pinned to the top of the window.
///
/// Kept free of capture state so it can be reasoned about — and tested — on
/// plain images. `ScrollCaptureController` owns the decisions; this owns the
/// arithmetic.
///
/// Row addressing goes through each image's own `bytesPerRow`. Deriving the
/// stride as `width * 4` is wrong whenever the window server pads rows for
/// alignment, and the error compounds row by row, so every sample after the
/// first row lands in the wrong place.
enum ScrollFrameAnalyzer {

    /// SAD (sum of absolute differences) above which two samples count as
    /// different content rather than compression or antialiasing noise.
    static let differenceThreshold: UInt64 = 8

    /// Registration needs some overlap with the previous frame. Reject invalid
    /// or out-of-frame shifts before callers round them into pixel integers.
    static func validatedVerticalShift(_ shift: CGFloat, frameHeight: Int) -> CGFloat? {
        guard frameHeight > 0, shift.isFinite, abs(shift) < CGFloat(frameHeight) else { return nil }
        return shift
    }

    /// A frame ready for comparison: raw bytes plus the geometry needed to
    /// address them. `data` keeps the pixel buffer alive for the scan.
    struct Frame {
        let data: CFData
        let bytes: UnsafePointer<UInt8>
        let width: Int
        let height: Int
        let bytesPerRow: Int
        let redOffset: Int
        let greenOffset: Int
        let blueOffset: Int

        /// Byte offset of a pixel, or nil when it falls outside the buffer.
        func offset(x: Int, y: Int) -> Int? {
            guard x >= 0, y >= 0, x < width, y < height else { return nil }
            let offset = y * bytesPerRow + x * 4
            guard offset + 3 < CFDataGetLength(data) else { return nil }
            return offset
        }
    }

    /// Wraps a `CGImage` for scanning. Returns nil for anything that isn't
    /// 8-bit, 32-bits-per-pixel — the byte offsets below only make sense there.
    static func frame(for image: CGImage) -> Frame? {
        let (minimumStride, strideOverflow) = image.width.multipliedReportingOverflow(by: 4)
        let (minimumBytes, sizeOverflow) = image.bytesPerRow.multipliedReportingOverflow(by: image.height)
        guard image.bitsPerComponent == 8, image.bitsPerPixel == 32,
              image.colorSpace?.model == .rgb, !image.bitmapInfo.contains(.floatComponents),
              image.width > 0, image.height > 0,
              !strideOverflow, !sizeOverflow, image.bytesPerRow >= minimumStride,
              let data = image.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else { return nil }
        // A buffer shorter than the geometry claims would read past the end.
        guard CFDataGetLength(data) >= minimumBytes else { return nil }
        let first: Bool
        switch image.alphaInfo {
        case .first, .premultipliedFirst, .noneSkipFirst: first = true
        case .last, .premultipliedLast, .noneSkipLast: first = false
        default: return nil
        }
        let order = image.bitmapInfo.intersection(.byteOrderMask)
        guard order == .byteOrderDefault || order == .byteOrder32Big || order == .byteOrder32Little else { return nil }
        // AlphaFirst describes significance, not the first byte in memory.
        // Match R/G/B by channel even when the two frames use different layouts.
        let little = order == .byteOrder32Little
        let rgb = first ? (little ? (2, 1, 0) : (1, 2, 3)) : (little ? (3, 2, 1) : (0, 1, 2))
        return Frame(data: data, bytes: bytes, width: image.width,
                     height: image.height, bytesPerRow: image.bytesPerRow,
                     redOffset: rgb.0, greenOffset: rgb.1, blueOffset: rgb.2)
    }

    /// Absolute difference of the three colour channels at one pixel.
    private static func pixelDifference(_ a: Frame, _ b: Frame, x: Int, y: Int) -> UInt64? {
        pixelDifference(a, b, x: x, yA: y, yB: y)
    }

    private static func pixelDifference(_ a: Frame, _ b: Frame, x: Int, yA: Int, yB: Int) -> UInt64? {
        guard let aOffset = a.offset(x: x, y: yA), let bOffset = b.offset(x: x, y: yB) else { return nil }
        let diff = abs(Int(a.bytes[aOffset + a.redOffset]) - Int(b.bytes[bOffset + b.redOffset]))
            + abs(Int(a.bytes[aOffset + a.greenOffset]) - Int(b.bytes[bOffset + b.greenOffset]))
            + abs(Int(a.bytes[aOffset + a.blueOffset]) - Int(b.bytes[bOffset + b.blueOffset]))
        return UInt64(diff)
    }

    /// The production registration operation, separated from screen permissions
    /// so generated overlapping viewports can verify its direction and precision.
    static func registeredVerticalShift(current: CGImage, previous: CGImage,
                                        headerHeight: Int = 0, rightMarginPx: Int = 0) -> CGFloat? {
        guard current.width == previous.width, current.height == previous.height,
              rightMarginPx >= 0, rightMarginPx < current.width else { return nil }
        var curImg = current
        var prevImg = previous
        let maxCropY = current.height / 5
        let cropY = min(max(0, headerHeight), maxCropY)
        let cropW = current.width - rightMarginPx
        let cropH = current.height - cropY
        if cropY > 0 || rightMarginPx > 0 {
            guard cropH > 20 && cropW > 20 else { return nil }
            let cropRect = CGRect(x: 0, y: cropY, width: cropW, height: cropH)
            guard let cc = current.cropping(to: cropRect),
                  let pc = previous.cropping(to: cropRect) else { return nil }
            curImg = cc
            prevImg = pc
        }

        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: prevImg)
        let handler = VNImageRequestHandler(cgImage: curImg, options: [:])
        guard (try? handler.perform([request])) != nil,
              let obs = request.results?.first as? VNImageTranslationAlignmentObservation else { return nil }
        // Vision returns a degenerate transform when registration fails on
        // blank, dark or repetitive content. The caller rounds this into an
        // Int, which traps on a non-finite value.
        let shift = obs.alignmentTransform.ty
        return ScrollFrameAnalyzer.validatedVerticalShift(shift, frameHeight: curImg.height)
    }

    /// Mean per-pixel RGB difference of the rows that a scroll of `offset`
    /// claims were already on screen. Zero when that distance is the real one.
    /// A repeated label ("Matcher", "Timeout") can make image registration
    /// prefer one row of movement; this cost stays high until the values line up.
    /// Columns that never line up at any distance — a playing GIF or video —
    /// are left out, so they cannot make the real distance look unmatched.
    static func verticalOverlapCost(current: CGImage, previous: CGImage, offset: Int,
                                    headerHeight: Int = 0, rightMarginPx: Int = 0,
                                    rowStep: Int = 1) -> Int? {
        guard current.width == previous.width, current.height == previous.height,
              let currentFrame = frame(for: current), let previousFrame = frame(for: previous) else { return nil }
        let columns = stableColumns(currentFrame, previousFrame, headerHeight: headerHeight, rightMarginPx: rightMarginPx)
        guard !columns.isEmpty else { return nil }
        guard let cost = overlapCost(currentFrame, previousFrame, offset: offset,
            headerHeight: headerHeight, columns: columns, rowStep: rowStep) else { return nil }
        return Int(cost)
    }

    /// Scroll distance whose overlapping rows agree. `hint` is the registration
    /// estimate. It is kept when those rows already match, and replaced when
    /// they don't — registration on a list of identical labels often returns
    /// the row pitch instead of the real scroll.
    static func bestVerticalOffset(current: CGImage, previous: CGImage, hint: CGFloat,
                                   headerHeight: Int = 0, rightMarginPx: Int = 0) -> Int? {
        guard current.width == previous.width, current.height == previous.height,
              let currentFrame = frame(for: current), let previousFrame = frame(for: previous) else { return nil }
        let columns = stableColumns(currentFrame, previousFrame, headerHeight: headerHeight, rightMarginPx: rightMarginPx)
        // Nothing on the page holds still. A viewport that is only a playing
        // video has no scroll distance to measure, and a guessed one would
        // invent rows.
        guard !columns.isEmpty else { return nil }
        let height = currentFrame.height
        func cost(_ offset: Int, _ rowStep: Int) -> UInt64? {
            overlapCost(currentFrame, previousFrame, offset: offset,
                headerHeight: headerHeight, columns: columns, rowStep: rowStep)
        }

        let hintPx = Int(round(hint))
        if hintPx > 0, hintPx < height {
            var refined: Int?
            var refinedCost = UInt64.max
            for candidate in (hintPx - 4)...(hintPx + 4) where candidate > 0 && candidate < height {
                guard let candidateCost = cost(candidate, 1), candidateCost < refinedCost else { continue }
                refinedCost = candidateCost
                refined = candidate
            }
            // Already lined up. Trust it even when a repeating pattern also
            // matches at some other distance. A merely cheap hint is not lined
            // up: a dark row can sit under the accept bar at the wrong distance.
            if let refined, refinedCost <= differenceThreshold { return refined }
        }

        let stride = max(1, height / 80)
        var coarse: Int?
        var coarseCost = UInt64.max
        var candidate = 1
        while candidate < height {
            if let candidateCost = cost(candidate, 4), candidateCost < coarseCost {
                coarseCost = candidateCost
                coarse = candidate
            }
            candidate += stride
        }
        guard let coarse else { return nil }
        var best: Int?
        var bestCost = UInt64.max
        let lower = max(1, coarse - stride)
        let upper = min(height - 1, coarse + stride)
        for refined in lower...upper {
            guard let refinedCost = cost(refined, 1), refinedCost < bestCost else { continue }
            bestCost = refinedCost
            best = refined
        }
        guard let best, bestCost <= 24 else { return nil }
        return best
    }

    /// Columns sampled across the page, skipping a scrollbar margin.
    private static func sampledColumns(width: Int, rightMarginPx: Int) -> [Int] {
        let lastX = max(1, width - max(0, rightMarginPx))
        let stepX = max(1, lastX / 24)
        var columns: [Int] = []
        var column = 0
        while column < lastX {
            columns.append(column)
            column += stepX
        }
        return columns
    }

    /// First row in a column that is not the same pixel as the previous frame.
    /// Rows above it are a pinned header or flat fill, and they are not a scroll signal.
    private static func firstMovedRow(_ current: Frame, _ previous: Frame, column: Int, headerHeight: Int) -> Int {
        var row = min(max(0, headerHeight), current.height)
        while row < current.height {
            guard let difference = pixelDifference(current, previous, x: column, y: row) else { return row }
            if difference > differenceThreshold { return row }
            row += 1
        }
        return current.height
    }

    /// Columns whose pixels line up at some vertical distance. A playing GIF
    /// or video changes in place and also misses every scroll distance, so
    /// those columns are omitted. The page beside the media still measures.
    private static func stableColumns(_ current: Frame, _ previous: Frame, headerHeight: Int, rightMarginPx: Int) -> [Int] {
        sampledColumns(width: current.width, rightMarginPx: rightMarginPx).filter { column in
            let start = firstMovedRow(current, previous, column: column, headerHeight: headerHeight)
            guard start < current.height else { return false }
            var bestFail = 1.0
            var offset = 1
            while offset < current.height - start {
                let fail = shiftFailFraction(current, previous, column: column, offset: offset, startRow: start)
                if fail < bestFail { bestFail = fail }
                if bestFail <= 0.25 { return true }
                offset += 1
            }
            return false
        }
    }

    /// Share of sampled rows in one column that miss a candidate scroll.
    /// Returns 1 when this distance is already too noisy, or when the overlap
    /// is too short to judge.
    private static func shiftFailFraction(_ current: Frame, _ previous: Frame, column: Int, offset: Int, startRow: Int) -> Double {
        let end = current.height - offset
        var row = min(max(startRow, 0), max(0, end - 1))
        guard end > row else { return 1 }
        let span = end - row
        let step = max(1, span / 32)
        let minimum = min(8, max(1, (span + step - 1) / step))
        var checked = 0
        var failed = 0
        while row < end {
            if let difference = pixelDifference(current, previous, x: column, yA: row, yB: row + offset) {
                checked += 1
                if difference > differenceThreshold { failed += 1 }
            }
            if checked >= minimum && Double(failed) / Double(checked) > 0.25 {
                return Double(failed) / Double(checked)
            }
            row += step
        }
        guard checked >= minimum else { return 1 }
        return checked > 0 ? Double(failed) / Double(checked) : 1
    }

    /// Rows already visible in `previous` after moving `offset` pixels.
    /// `current`'s bottom `offset` rows are the newly revealed ones, so the
    /// overlap is everything above them.
    private static func overlapCost(_ current: Frame, _ previous: Frame, offset: Int,
                                    headerHeight: Int, columns: [Int], rowStep: Int) -> UInt64? {
        let height = current.height
        guard offset > 0, offset < height, rowStep > 0, !columns.isEmpty else { return nil }
        let end = height - offset
        // A pinned header matches in place, so it disagrees with every scrolled
        // overlap and would hide the real distance. Skip it.
        var row = min(max(0, headerHeight), max(0, end - 1))
        while row < end {
            var unchanged = true
            var counted = 0
            for column in columns {
                if let difference = pixelDifference(current, previous, x: column, yA: row, yB: row) {
                    counted += 1
                    // One changed glyph is enough. Averaging it into a dark row
                    // made a whole list look pinned, and the scroll was never measured.
                    if difference > differenceThreshold { unchanged = false; break }
                }
            }
            if counted == 0 || !unchanged { break }
            row += 1
        }
        // Keep the strongest sample on each row. A dark activity list is mostly
        // one fill color, and the text is one thin column. Averaging that column
        // into the fill, or into the strongest tenth of the fill, calls a
        // one-row mistake a match and the stitch skips the rows in between.
        var samples: [UInt64] = []
        while row < end {
            let previousRow = row + offset
            for column in columns {
                if let difference = pixelDifference(current, previous, x: column, yA: row, yB: previousRow) {
                    samples.append(difference)
                }
            }
            row += rowStep
        }
        guard !samples.isEmpty else { return nil }
        samples.sort()
        let samplesPerRow = max(1, columns.count)
        let kept = max(1, samples.count / samplesPerRow)
        let strongest = samples.suffix(kept)
        return strongest.reduce(0, +) / UInt64(kept)
    }

    /// Appends the newly revealed rows at the bottom of the scroll.
    ///
    /// The overlap is left as it was. Repainting the whole new frame over it
    /// copies a sticky header onto the rows that just scrolled off, so those
    /// rows disappear at every seam. Copy-blend of only the new tail also
    /// avoids stacking a second translucent copy of the overlap. Return nil
    /// on failure so the caller retains the last stitched reference.
    static func appendedImage(existing: CGImage, current: CGImage, offsetPx: Int) -> CGImage? {
        guard existing.width == current.width, existing.height >= current.height,
              offsetPx > 0, offsetPx < current.height else { return nil }
        let (totalHeight, overflow) = existing.height.addingReportingOverflow(offsetPx)
        guard !overflow else { return nil }
        let width = current.width
        guard let tail = current.cropping(to: CGRect(x: 0, y: current.height - offsetPx, width: width, height: offsetPx)) else {
            return nil
        }
        let colorSpace = existing.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(data: nil, width: width, height: totalHeight,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bitmapInfo) else { return nil }
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        context.draw(existing, in: CGRect(x: 0, y: offsetPx, width: width, height: existing.height))
        context.draw(tail, in: CGRect(x: 0, y: 0, width: width, height: offsetPx))
        return context.makeImage()
    }

    /// Compare visible RGB pixels directly, avoiding a TIFF encode and its
    /// temporary full-frame allocation on every settlement poll. Padding and
    /// unused alpha bytes are deliberately excluded.
    static func pixelsEqual(current: CGImage, previous: CGImage) -> Bool {
        guard current.width == previous.width, current.height == previous.height,
              let a = frame(for: current), let b = frame(for: previous) else { return false }
        let sameLayout = a.redOffset == b.redOffset && a.greenOffset == b.greenOffset && a.blueOffset == b.blueOffset
        for y in 0..<a.height {
            if sameLayout && memcmp(a.bytes + y * a.bytesPerRow, b.bytes + y * b.bytesPerRow, a.width * 4) == 0 { continue }
            for x in 0..<a.width {
                if pixelDifference(a, b, x: x, y: y) != 0 { return false }
            }
        }
        return true
    }

    /// Width in pixels of the changing strip at the right edge — the scrollbar,
    /// which must be excluded from matching or it drags the alignment with it.
    ///
    /// Returns 0 when the right edge is static, or nil when the two frames
    /// can't be compared at all (different sizes, unsupported pixel format).
    static func scrollbarWidth(current: CGImage, previous: CGImage) -> Int? {
        guard current.width == previous.width, current.height == previous.height,
              let a = frame(for: current), let b = frame(for: previous) else { return nil }

        let rowStart = a.height * 2 / 10
        let rowEnd = a.height * 8 / 10
        guard rowEnd > rowStart else { return 0 }
        let rowStep = max(1, (rowEnd - rowStart) / 40)

        var width = 0
        let maxScanCols = min(50, a.width / 8)
        for columnOffset in 0..<max(0, maxScanCols) {
            let column = a.width - 1 - columnOffset
            var sad: UInt64 = 0
            var samples = 0
            for row in stride(from: rowStart, to: rowEnd, by: rowStep) {
                guard let difference = pixelDifference(a, b, x: column, y: row) else { continue }
                sad += difference
                samples += 1
            }
            guard samples > 0 else { continue }

            if sad / UInt64(samples) > differenceThreshold {
                width = columnOffset + 1
            } else if width > 0 {
                break  // found the inner edge of the changing strip
            }
        }
        return width
    }

    /// Extra pixels to ignore past a real scrollbar. A wide band of motion is
    /// a video or a resizing edge, not a scrollbar, so it stays in the frame
    /// and the column filter decides whether it can be aligned.
    static func trailingMargin(forScrollbarWidth width: Int) -> Int {
        guard width >= 3, width <= 40 else { return 0 }
        return width + 4
    }

    /// How many rows at the top of the frame are unchanged — a pinned header
    /// that must not be stitched in again with every strip.
    ///
    /// Returns the row index of the first changed row; `height` when the whole
    /// frame is unchanged, and nil when the frames can't be compared.
    static func frozenTopRows(current: CGImage, previous: CGImage, rightMarginPx: Int) -> Int? {
        guard current.width == previous.width, current.height == previous.height,
              let a = frame(for: current), let b = frame(for: previous) else { return nil }

        let lastColumn = max(1, a.width - max(0, rightMarginPx))
        let columnStep = 4

        for row in 0..<a.height {
            var sad: UInt64 = 0
            var samples = 0
            for column in stride(from: 0, to: lastColumn, by: columnStep) {
                guard let difference = pixelDifference(a, b, x: column, y: row) else { continue }
                sad += difference
                samples += 1
            }
            // A row we couldn't sample counts as changed, so detection stops
            // rather than silently treating the whole frame as frozen.
            let average = samples > 0 ? sad / UInt64(samples) : UInt64.max
            if average > differenceThreshold { return row }
        }
        return a.height
    }
}

/// How far automatic scroll capture moves the page between frames.
///
/// A "line" wheel event is the wrong unit. In a terminal one line can be a
/// whole page, and posting another event after a missed stitch is what runs
/// the text off screen before the next frame can be saved.
enum ScrollAutoScroll {
    /// What the last settled frame did, relative to the frame before it.
    enum Step {
        /// The new rows were appended.
        case stitched
        /// The page did not move. A caret blink counts as this once it settles.
        case unmoved
        /// The page moved and the new frame does not overlap the previous one.
        case lost
        /// The session ended while this frame was being read.
        case stopped
    }

    /// Points to scroll in one step. The fraction stays under half the
    /// viewport so the next frame still overlaps the previous one.
    static func stepPoints(viewportPoints: CGFloat, speed: Int) -> CGFloat {
        guard viewportPoints.isFinite, viewportPoints > 1 else { return 1 }
        let fraction: CGFloat
        switch speed {
        case 1: fraction = 0.22
        case 2: fraction = 0.30
        case 4: fraction = 0.42
        default: fraction = 0.36
        }
        return (viewportPoints * min(fraction, 0.45) * 2).rounded() / 2
    }

    /// A lost overlap ends the capture only when a second settled frame,
    /// taken without scrolling, still does not line up. A caret that
    /// settles back to the same pixels is not the end. The retry itself
    /// does not post a wheel event.
    static func stopsWithoutAnotherScroll(first: Step, retried: Step) -> Bool {
        first == .lost && retried == .lost
    }
}
