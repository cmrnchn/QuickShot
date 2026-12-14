import Cocoa
import ScreenCaptureKit
import Vision

// MARK: - ScrollCaptureController

/// Scroll capture engine:
///
/// - **`CGWindowListCreateImage`** for on-demand frame capture — each grab is a
///   complete, compositor-finished snapshot. No stream management, no stale frames.
/// - **Direct visible-pixel comparison** — two consecutive identical pixel buffers
///   = content has truly stopped rendering. Zero tolerance, no false positives.
/// - **Timer-driven `captureAndCompare`** on a dedicated serial queue — consistent
///   timing, no main-thread contention.
/// - **Incremental stitching** — new content is merged into `mergedImage` immediately
///   after each match, keeping memory bounded (no storing all raw strips).
/// - **Vision-only offset detection** — `VNTranslationalImageRegistrationRequest`
///   for pixel-precise scroll offset measurement.
/// - **Programmatic scrolling** via one pixel step at a time. A step that
///   loses overlap is not followed by another wheel event.
/// - **Frozen header detection** — identifies sticky headers and excludes from stitching.
/// - **Scrollbar exclusion** — auto-detects scrollbar width, excludes from comparisons.
/// - **Max height: 30,000 pixels** (configurable via UserDefaults).
@MainActor
final class ScrollCaptureController {

    // MARK: - Public state

    private(set) var stripCount: Int = 0
    private(set) var stitchedImage: CGImage?
    private(set) var stitchedPixelSize: CGSize = .zero
    /// Pixel height of one captured screen. Page screenshots are cut to this,
    /// capped so a single page stays readable.
    private(set) var viewportPixelHeight: Int = 0
    private(set) var isActive: Bool = false
    private(set) var frozenTopHeight: CGFloat = 0
    private var isCancelled: Bool = false

    /// Current estimated total height of the final image (points).
    var estimatedTotalHeight: CGFloat {
        guard let merged = mergedImage else { return 0 }
        return CGFloat(merged.height) / backingScale
    }

    // MARK: - Callbacks

    var onStripAdded:  ((Int) -> Void)?
    var onSessionDone: ((NSImage?) -> Void)?
    var onAutoScrollStarted: (() -> Void)?
    var onPreviewUpdated: ((NSImage) -> Void)?

    // MARK: - Config

    var excludedWindowIDs: [CGWindowID] = []

    // MARK: - Settings

    private var autoScrollEnabled: Bool = false
    private var autoScrollSpeed: Int = 3
    private var maxScrollHeight: Int = 30000
    private var frozenDetectionEnabled: Bool = true

    // MARK: - Private

    private let captureRect: NSRect
    private let screen: NSScreen
    private let backingScale: CGFloat

    // Dedicated serial queue for capture-and-compare (off main thread)
    private let captureQueue = DispatchQueue(label: "macshot.scrollcapture", qos: .userInitiated)

    // Frame state
    private var shotA: CGImage?          // previous frame
    private var shotB: CGImage?          // current frame
    private var mergedImage: CGImage?    // accumulated stitched result
    private var headerHeight: Int = 0    // frozen header height in pixels
    private var headerDetectionDone: Bool = false
    private var headerDetectionSamples: Int = 0

    // Scrollbar exclusion
    private var rightMarginPx: Int = 0
    private var rightMarginDetected: Bool = false

    // Match tracking
    private var didReportFirstMatch: Bool = false
    private var hasScrolledOnce: Bool = false
    private var consecutiveZeroShifts: Int = 0
    private let maxZeroShiftsBeforeStop: Int = 6

    // Scroll monitors (for manual scroll)
    private var scrollMonitorGlobal: Any?
    private var scrollMonitorLocal:  Any?

    // Auto-scroll
    private(set) var autoScrollActive: Bool = false
    private var autoScrollTask: Task<Void, Never>?

    // Manual scroll throttle
    private let manualCaptureInterval: TimeInterval = 0.15
    private var lastCaptureTime: TimeInterval = 0
    private var pendingCaptureTask: Task<Void, Never>?
    private var settlementTimer: Timer?
    private let settlementInterval: TimeInterval = 0.25

    // Guard: only one capture at a time
    private var isCapturing: Bool = false

    // Target app for scroll events
    private var targetAppPID: pid_t = 0

    // CGWindowList capture config
    private var targetWindowID: CGWindowID = kCGNullWindowID
    private var captureRectCG: CGRect = .zero  // CG coordinates (top-left origin)

    // MARK: - Init

    init(captureRect: NSRect, screen: NSScreen) {
        self.captureRect = captureRect
        self.screen      = screen
        self.backingScale = screen.backingScaleFactor
    }

    // MARK: - Session

    func startSession() async {
        guard !isActive, !isCancelled else { return }

        let ud = UserDefaults.standard
        autoScrollEnabled = ud.object(forKey: "scrollAutoScrollEnabled") as? Bool ?? false
        autoScrollSpeed = ud.object(forKey: "scrollAutoScrollSpeed") as? Int ?? 3
        maxScrollHeight = ud.object(forKey: "scrollMaxHeight") as? Int ?? 30000
        frozenDetectionEnabled = ud.object(forKey: "scrollFrozenDetection") as? Bool ?? true

        // Convert AppKit coords to CG coords (top-left origin) for CGWindowListCreateImage
        let primaryScreenH = NSScreen.screens.first?.frame.height ?? screen.frame.height
        captureRectCG = CGRect(
            x: captureRect.origin.x,
            y: primaryScreenH - captureRect.maxY,
            width: captureRect.width,
            height: captureRect.height
        )

        // Find the target window under the capture region
        resolveTargetWindow()

        // Capture first settled frame
        guard let firstFrame = await captureSettledFrame() else {
            if !isCancelled { onSessionDone?(nil) }
            return
        }
        guard !isCancelled else { return }

        isActive = true
        shotA = firstFrame
        shotB = nil
        mergedImage = firstFrame
        headerHeight = 0
        headerDetectionDone = false
        headerDetectionSamples = 0
        rightMarginPx = 0
        rightMarginDetected = false
        didReportFirstMatch = false
        hasScrolledOnce = false
        consecutiveZeroShifts = 0
        frozenTopHeight = 0
        stripCount = 1

        stitchedImage = firstFrame
        stitchedPixelSize = CGSize(width: CGFloat(firstFrame.width), height: CGFloat(firstFrame.height))
        viewportPixelHeight = firstFrame.height
        emitPreview()
        onStripAdded?(stripCount)

        if autoScrollEnabled {
            startAutoScroll()
        } else {
            startManualScrollMonitors()
        }
    }

    private var finishingManually = false
    private(set) var completionWarning: String?

    func requestStop() {
        guard isActive, !autoScrollActive else { stopSession(); return }
        guard !finishingManually else { return }
        finishingManually = true
        settlementTimer?.invalidate()
        settlementTimer = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            while self.isActive && self.isCapturing {
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            guard self.isActive else { return }
            self.isCapturing = true
            let result = await self.captureAndCompare()
            self.isCapturing = false
            guard self.isActive else { return }
            if result == .lost || result == .stopped {
                self.completionWarning = "Scroll capture stopped early. The preview contains the rows QuickShot could match."
            }
            self.stopSession()
        }
    }

    func stopSession() {
        // The HUD (and its Stop button) is on screen before `isActive` becomes
        // true — startSession first awaits a settled frame, which can take a
        // couple of seconds on a page with a blinking caret or a clock. A stop
        // in that window used to do nothing at all, and the session then
        // installed its scroll monitors anyway.
        guard isActive || !isCancelled else { return }
        guard isActive else {
            isCancelled = true
            onSessionDone?(nil)
            return
        }
        isActive = false

        autoScrollTask?.cancel(); autoScrollTask = nil
        settlementTimer?.invalidate(); settlementTimer = nil
        pendingCaptureTask?.cancel(); pendingCaptureTask = nil
        if let m = scrollMonitorGlobal { NSEvent.removeMonitor(m); scrollMonitorGlobal = nil }
        if let m = scrollMonitorLocal  { NSEvent.removeMonitor(m); scrollMonitorLocal  = nil }
        autoScrollActive = false

        // Deliver final image
        let finalImage: NSImage?
        if let cg = mergedImage {
            let ptSize = CGSize(width: CGFloat(cg.width) / backingScale,
                                height: CGFloat(cg.height) / backingScale)
            finalImage = NSImage(cgImage: cg, size: ptSize)
        } else {
            finalImage = nil
        }
        onSessionDone?(finalImage)
    }

    func cancelSession() {
        // Cancellation is also valid while the initial settled frame is being
        // captured, before `isActive` becomes true. The cancelled flag keeps
        // that asynchronous startup from installing monitors after the UI has
        // already been dismissed.
        isCancelled = true
        isActive = false

        autoScrollTask?.cancel(); autoScrollTask = nil
        settlementTimer?.invalidate(); settlementTimer = nil
        pendingCaptureTask?.cancel(); pendingCaptureTask = nil
        if let m = scrollMonitorGlobal { NSEvent.removeMonitor(m); scrollMonitorGlobal = nil }
        if let m = scrollMonitorLocal  { NSEvent.removeMonitor(m); scrollMonitorLocal  = nil }
        autoScrollActive = false
    }

    // MARK: - Target window/app management

    /// Finds the window ID under the capture region center for targeted capture.
    private func resolveTargetWindow() {
        let centerX = captureRectCG.midX
        let centerY = captureRectCG.midY

        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return }

        let excluded = Set(excludedWindowIDs)
        for info in windowList {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: CGFloat],
                  let winID = info[kCGWindowNumber as String] as? Int,
                  !excluded.contains(CGWindowID(winID))
            else { continue }

            let x = boundsDict["X"] ?? 0
            let y = boundsDict["Y"] ?? 0
            let w = boundsDict["Width"] ?? 0
            let h = boundsDict["Height"] ?? 0
            let cgRect = CGRect(x: x, y: y, width: w, height: h)

            if cgRect.contains(CGPoint(x: centerX, y: centerY)) {
                targetAppPID = info[kCGWindowOwnerPID as String] as? pid_t ?? 0
                if cgRect.contains(captureRectCG) { targetWindowID = CGWindowID(winID) }
                return
            }
        }
    }

    private func activateTargetApp() {
        guard targetAppPID != 0 else { return }
        NSRunningApplication(processIdentifier: targetAppPID)?.activate(options: [])
    }

    // MARK: - Frame capture via CGWindowListCreateImage

    /// Captures the screen region using CGWindowListCreateImage.
    /// Returns a complete, compositor-finished snapshot — no stream management needed.
    private func captureFrame() -> CGImage? {
        if targetWindowID != kCGNullWindowID {
            return CGWindowListCreateImage(captureRectCG, .optionIncludingWindow, targetWindowID, .boundsIgnoreFraming)
        }
        let options: CGWindowListOption = [.optionOnScreenOnly]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        let excluded = Set(excludedWindowIDs)
        let windows = list.compactMap { $0[kCGWindowNumber as String] as? NSNumber }
            .filter { !excluded.contains($0.uint32Value) }
        return CGImage(windowListFromArrayScreenBounds: captureRectCG, windowArray: windows as CFArray, imageOption: .boundsIgnoreFraming)

    }

    /// Captures a settled frame: prefers two consecutive pixel-identical buffers,
    /// but returns the latest complete compositor frame when a live region (a
    /// caret, clock, video, or animated scrollbar) prevents byte-for-byte
    /// equality. Requiring perfect equality made auto-scroll declare repeated
    /// failures after only a few small wheel bursts, so it stopped before a
    /// viewport had been captured.
    private func captureSettledFrame() async -> CGImage? {
        var previousCG: CGImage? = nil
        var waitNs: UInt64 = 20_000_000

        // Ten samples give normal scroll animations time to finish without
        // turning a blinking caret into a multi-second stall per scroll step.
        for _ in 0..<10 {
            guard !isCancelled, !Task.isCancelled else { return nil }
            guard let cg = captureFrame() else {
                try? await Task.sleep(nanoseconds: 30_000_000)
                continue
            }
            if let previous = previousCG {
                let equal = await withCheckedContinuation { cont in
                    captureQueue.async {
                        cont.resume(returning: ScrollFrameAnalyzer.pixelsEqual(current: cg, previous: previous))
                    }
                }
                guard !isCancelled, !Task.isCancelled else { return nil }
                if equal { return cg }
            }

            previousCG = cg
            try? await Task.sleep(nanoseconds: waitNs)
            waitNs = min(waitNs * 3 / 2, 80_000_000)
        }

        // Offset registration still needs to verify the overlap before this
        // fallback can be appended to the capture.
        return previousCG
    }

    // MARK: - Auto-scroll

    private func startAutoScroll() {
        guard isActive, !finishingManually else { return }
        autoScrollActive = true
        onAutoScrollStarted?()

        let primaryScreenH = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let cursorX = captureRect.midX
        let cursorY = primaryScreenH - captureRect.midY
        CGWarpMouseCursorPosition(CGPoint(x: cursorX, y: cursorY))

        activateTargetApp()

        let viewportPoints = CGFloat(max(viewportPixelHeight, 1)) / max(backingScale, 1)
        let step = ScrollAutoScroll.stepPoints(viewportPoints: viewportPoints, speed: autoScrollSpeed)

        autoScrollTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self = self, self.isActive, self.autoScrollActive else { return }
            await self.autoScrollLoop(stepPoints: step)
        }
    }

    /// One step, then wait until that step is stitched. A missed stitch does
    /// not post another wheel event: that second event is what ran the text
    /// off the screen while the capture stopped.
    private func autoScrollLoop(stepPoints: CGFloat) async {
        var lineFallback = false
        var unmovedBeforeFirstStitch = 0

        while isActive && autoScrollActive {
            while isCapturing {
                try? await Task.sleep(nanoseconds: 20_000_000)
                if !isActive || !autoScrollActive { return }
            }

            guard canSendScroll else {
                completionWarning = "Automatic scrolling stopped because the pointer left the capture area or the original window lost focus."
                stopSession()
                return
            }
            if lineFallback {
                postLineScroll(lines: 1)
            } else {
                await postPixelScroll(points: stepPoints)
            }
            if !isActive || !autoScrollActive { return }

            let outcome = await stitchSettledFrame()
            if !isActive || !autoScrollActive { return }

            switch outcome {
            case .stitched:
                unmovedBeforeFirstStitch = 0
            case .unmoved:
                if !hasScrolledOnce && consecutiveZeroShifts >= 8 {
                    completionWarning = "The selected area did not scroll."
                    stopSession()
                    return
                }
                if !didReportFirstMatch {
                    unmovedBeforeFirstStitch += 1
                    if unmovedBeforeFirstStitch >= 2 { lineFallback = true }
                }
            case .lost:
                let retried = await stitchSettledFrame()
                if !isActive || !autoScrollActive { return }
                if retried == .stitched {
                    unmovedBeforeFirstStitch = 0
                } else if ScrollAutoScroll.stopsWithoutAnotherScroll(first: .lost, retried: retried) {
                    completionWarning = "Scroll capture stopped early. The preview contains the rows QuickShot could match."
                    stopSession()
                    return
                }
            case .stopped:
                completionWarning = "QuickShot could no longer read the selected area. The preview contains the rows captured so far."
                stopSession()
                return
            }

            if let merged = mergedImage, maxScrollHeight > 0, merged.height >= maxScrollHeight {
                stopSession()
                return
            }

            try? await Task.sleep(nanoseconds: 40_000_000)
        }
    }

    /// Pixel step in small pieces with an explicit end phase. One instant
    /// delta of a few hundred points is a flick: the terminal coasts and the
    /// text is gone before the next frame. `points` is in screen points.
    private func postPixelScroll(points: CGFloat) async {
        let total = max(1, Int(points.rounded()))
        var sent = 0
        var first = true
        while sent < total {
            if !isActive || !autoScrollActive { return }
            let piece = min(24, total - sent)
            postScrollEvent(delta: Int32(-piece), units: .pixel, phase: first ? 1 : 2)
            first = false
            sent += piece
            try? await Task.sleep(nanoseconds: 16_000_000)
        }
        postScrollEvent(delta: 0, units: .pixel, phase: 4)
    }

    /// One line, used only when pixel steps do not move the target at all.
    private func postLineScroll(lines: Int32) {
        postScrollEvent(delta: -max(1, lines), units: .line, phase: 0)
    }

    private var canSendScroll: Bool {
        targetAppPID != 0 &&
            NSWorkspace.shared.frontmostApplication?.processIdentifier == targetAppPID &&
            captureRect.contains(NSEvent.mouseLocation)
    }

    private func postScrollEvent(delta: Int32, units: CGScrollEventUnit, phase: Int64) {
        guard canSendScroll, let event = CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 1,
                                  wheel1: delta, wheel2: 0, wheel3: 0) else { return }
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: units == .pixel ? 1 : 0)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        if units == .pixel {
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(delta))
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(delta))
        }
        event.post(tap: .cghidEventTap)
    }

    private func stitchSettledFrame() async -> ScrollAutoScroll.Step {
        while isCapturing {
            try? await Task.sleep(nanoseconds: 20_000_000)
            if !isActive || !autoScrollActive { return .stopped }
        }
        isCapturing = true
        let outcome = await captureAndCompare()
        isCapturing = false
        return outcome
    }

    /// The core capture-and-compare cycle.
    /// Waits for the frame to settle, then measures the scroll and appends
    /// the new rows. A frame that moved without an overlap is `.lost`. A
    /// frame that did not move is `.unmoved`. Neither result posts a scroll.
    private func captureAndCompare() async -> ScrollAutoScroll.Step {
        // Initial delay for scroll animation to begin
        try? await Task.sleep(nanoseconds: 50_000_000)  // 50ms

        guard let currentFrame = await captureSettledFrame(), isActive, !Task.isCancelled else { return .stopped }
        guard let previousFrame = shotA ?? mergedImage?.cropping(to: CGRect(
            x: 0, y: 0, width: currentFrame.width, height: currentFrame.height
        )) else {
            shotA = currentFrame
            return .unmoved
        }

        // Scrollbar detection (once)
        if !rightMarginDetected {
            detectRightMargin(current: currentFrame, previous: previousFrame)
        }

        // Compute offset via Vision
        guard let offset = visionShift(current: currentFrame, previous: previousFrame) else {
            if await framesMatch(currentFrame, previousFrame) {
                return noteUnmoved()
            }
            return .lost
        }

        let offsetPx = Int(round(offset))
        guard offsetPx > 0 else { return noteUnmoved() }

        // This is a settled frame: preserve even a short final scroll at the
        // bottom of a page. The manual in-motion path still accumulates tiny
        // movements to avoid repeatedly stitching animation samples.
        consecutiveZeroShifts = 0
        hasScrolledOnce = true

        // Header detection (first few frames)
        if frozenDetectionEnabled && !headerDetectionDone {
            detectHeader(current: currentFrame, previous: previousFrame, shiftPx: offsetPx)
        }

        // Retain every measured row; subtracting a row per strip steadily
        // shortens the page and breaks continuity at subsequent seams.
        let safeOffset = offsetPx

        // Incremental stitch: merge new content into mergedImage
        guard mergeNewContent(currentFrame: currentFrame, offsetPx: safeOffset) else { return .lost }

        shotA = currentFrame
        stripCount += 1
        didReportFirstMatch = true

        emitPreview()
        onStripAdded?(stripCount)

        return .stitched
    }

    /// The page did not move. After a real scroll has been stitched, several
    /// of these in a row means the bottom of the page.
    private func noteUnmoved() -> ScrollAutoScroll.Step {
        consecutiveZeroShifts += 1
        if hasScrolledOnce && consecutiveZeroShifts >= maxZeroShiftsBeforeStop {
            stopSession()
            return .stopped
        }
        return .unmoved
    }

    private func framesMatch(_ current: CGImage, _ previous: CGImage) async -> Bool {
        await withCheckedContinuation { continuation in
            captureQueue.async {
                continuation.resume(returning: ScrollFrameAnalyzer.pixelsEqual(current: current, previous: previous))
            }
        }
    }

    /// Merges the newly-scrolled content from `currentFrame` into `mergedImage`.
    /// Only the new rows (below the overlap region) are appended.
    @discardableResult
    private func mergeNewContent(currentFrame: CGImage, offsetPx: Int) -> Bool {
        guard let existing = mergedImage,
              let merged = ScrollFrameAnalyzer.appendedImage(existing: existing, current: currentFrame,
                offsetPx: offsetPx) else { return false }
        mergedImage = merged
        stitchedImage = merged
        stitchedPixelSize = CGSize(width: CGFloat(merged.width), height: CGFloat(merged.height))
        return true
    }

    private func stopAutoScroll() {
        autoScrollActive = false
        autoScrollTask?.cancel(); autoScrollTask = nil
    }

    func toggleAutoScroll() {
        guard isActive, !finishingManually else { return }
        if autoScrollActive {
            stopAutoScroll()
            startManualScrollMonitors()
        } else {
            if let m = scrollMonitorGlobal { NSEvent.removeMonitor(m); scrollMonitorGlobal = nil }
            if let m = scrollMonitorLocal  { NSEvent.removeMonitor(m); scrollMonitorLocal  = nil }
            settlementTimer?.invalidate(); settlementTimer = nil
            startAutoScroll()
        }
    }

    // MARK: - Manual scroll

    private func startManualScrollMonitors() {
        scrollMonitorGlobal = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] _ in
            self?.onManualScrollEvent()
        }
        scrollMonitorLocal = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.onManualScrollEvent()
            return event
        }
    }

    private func onManualScrollEvent() {
        guard isActive, !finishingManually else { return }

        // After scrolling stops, do a final settled capture (pixel comparison)
        settlementTimer?.invalidate()
        settlementTimer = Timer.scheduledTimer(withTimeInterval: settlementInterval, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in await self.settledCapture() }
        }

        // During scrolling, grab and process frames immediately at a fixed interval —
        // no pixel settlement. This ensures we capture content continuously even with
        // small selection areas where a single scroll gesture can move past the entire
        // viewport.
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastCaptureTime >= manualCaptureInterval else { return }
        lastCaptureTime = now

        grabAndProcess()
    }

    /// Immediate frame grab + process during active scrolling. No pixel settlement —
    /// just captures whatever is on screen right now and tries to stitch it.
    private func grabAndProcess() {
        guard isActive, !isCapturing else { return }
        isCapturing = true
        defer { isCapturing = false }

        guard let currentFrame = captureFrame() else { return }
        guard let previousFrame = shotA else {
            shotA = currentFrame
            return
        }

        if !rightMarginDetected {
            detectRightMargin(current: currentFrame, previous: previousFrame)
        }

        guard let offset = visionShift(current: currentFrame, previous: previousFrame) else { return }

        let offsetPx = Int(round(offset))
        guard offsetPx > 0 else { return }

        // A short move still has to be stitched. Ignoring it left shotA behind,
        // and the next frame could jump past a whole screen of rows.
        hasScrolledOnce = true
        consecutiveZeroShifts = 0

        if frozenDetectionEnabled && !headerDetectionDone {
            detectHeader(current: currentFrame, previous: previousFrame, shiftPx: offsetPx)
        }

        let safeOffset = offsetPx
        guard mergeNewContent(currentFrame: currentFrame, offsetPx: safeOffset) else { return }

        shotA = currentFrame
        stripCount += 1
        didReportFirstMatch = true

        emitPreview()
        onStripAdded?(stripCount)
        if maxScrollHeight > 0, stitchedPixelSize.height >= CGFloat(maxScrollHeight) { stopSession() }
    }

    /// Final settled capture after scrolling stops — uses full pixel settlement.
    private func settledCapture() async {
        guard isActive, !isCapturing else { return }
        isCapturing = true
        defer { isCapturing = false }

        let outcome = await captureAndCompare()
        if outcome == .lost && isActive && !finishingManually {
            completionWarning = "Scroll capture stopped early. The preview contains the rows QuickShot could match."
            stopSession()
        }
    }

    // MARK: - Vision shift detection

    /// Vision framework translational image registration.
    /// Crops out frozen header and/or scrollbar for more accurate results.
    private func visionShift(current: CGImage, previous: CGImage) -> CGFloat? {
        let header = headerDetectionDone ? headerHeight : 0
        let hint = ScrollFrameAnalyzer.registeredVerticalShift(current: current, previous: previous,
            headerHeight: header, rightMarginPx: rightMarginPx) ?? 0
        guard let offset = ScrollFrameAnalyzer.bestVerticalOffset(current: current, previous: previous,
            hint: hint, headerHeight: header, rightMarginPx: rightMarginPx),
              current.height - offset - header >= max(8, current.height / 12) else { return nil }
        return CGFloat(offset)
    }

    // MARK: - Scrollbar detection

    private func detectRightMargin(current: CGImage, previous: CGImage) {
        // Only mark detection as done once a comparable pair actually arrived.
        // Setting it up front let one odd pair (a resize mid-session, say)
        // disable scrollbar exclusion for the rest of the capture.
        guard let scrollbarWidth = ScrollFrameAnalyzer.scrollbarWidth(current: current, previous: previous) else { return }
        rightMarginDetected = true

        rightMarginPx = ScrollFrameAnalyzer.trailingMargin(forScrollbarWidth: scrollbarWidth)
    }

    // MARK: - Header (frozen region) detection

    private func detectHeader(current: CGImage, previous: CGImage, shiftPx: Int) {
        guard shiftPx > 5 else { return }
        guard let frozenRows = ScrollFrameAnalyzer.frozenTopRows(
            current: current, previous: previous, rightMarginPx: rightMarginPx) else { return }

        let h = current.height
        // Nothing changed anywhere: this pair says nothing about a header, so
        // leave detection open for the next frame instead of freezing the
        // whole capture area.
        guard frozenRows < h else { return }

        if frozenRows >= 10 && frozenRows < (h * 6 / 10) {
            headerDetectionSamples += 1

            if headerDetectionSamples == 1 {
                headerHeight = frozenRows
                frozenTopHeight = CGFloat(headerHeight) / backingScale
                headerDetectionDone = true
            } else {
                if abs(frozenRows - headerHeight) <= 5 {
                    headerHeight = min(headerHeight, frozenRows)
                    frozenTopHeight = CGFloat(headerHeight) / backingScale
                } else {
                    headerHeight = 0
                    frozenTopHeight = 0
                }
                headerDetectionDone = true
            }
        } else if frozenRows < 10 {
            headerDetectionDone = true
        }
    }

    // MARK: - Preview

    private func emitPreview() {
        guard let cg = mergedImage, let callback = onPreviewUpdated else { return }
        let ptSize = CGSize(width: CGFloat(cg.width) / backingScale,
                            height: CGFloat(cg.height) / backingScale)
        callback(NSImage(cgImage: cg, size: ptSize))
    }
}
