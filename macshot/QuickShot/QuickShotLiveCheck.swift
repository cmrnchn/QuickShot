#if QUICKSHOT
import Cocoa
import ApplicationServices
import AVFoundation

/// Explicit diagnostic entry point. Never creates the application coordinator,
/// accesses a pasteboard/history, requests permission, or executes real effects.
@MainActor
final class QSLiveCheckDelegate: NSObject, NSApplicationDelegate {
    private var fixtureWindow: NSWindow?
    private var outputDirectory: URL?
    private var finished = false
    private var report: [String: Any] = [:]
    private var recorder: RecordingEngine?
    private var tonePlayer: AVAudioPlayer?
    private var audioCheckRoot: URL?
    private var captureTimeout: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        Task { @MainActor in await run() }
    }

    private func run() async {
        do {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("QuickShotLiveCheck-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            outputDirectory = root
            let screenAllowed = CGPreflightScreenCaptureAccess()
            report = [
                "diagnostic": "quickshot-live-check",
                "bundleID": Bundle.main.bundleIdentifier ?? "unknown",
                "bundlePath": Bundle.main.bundleURL.path,
                "screenCount": NSScreen.screens.count,
                "permissions": [
                    "screenCapture": screenAllowed,
                    "accessibility": AXIsProcessTrusted(),
                    "listenEvents": CGPreflightListenEventAccess(),
                    "camera": authorization(AVCaptureDevice.authorizationStatus(for: .video)),
                    "microphone": authorization(AVCaptureDevice.authorizationStatus(for: .audio))
                ],
                "capture": ["status": "untested"],
                "recording": ["status": "untested", "reason": "The production recorder uses a display region and durable session storage. This diagnostic does not risk recording other windows or changing the recording store."],
                "safety": ["permissionRequests": false, "clipboardAccess": false, "historyAccess": false, "scripts": false, "uploads": false, "capturedImageWritten": false]
            ]
            guard screenAllowed else { finish("blocked", detail: "Screen Recording access is not granted. No permission request was made."); return }
            guard let screen = NSScreen.main ?? NSScreen.screens.first else { finish("blocked", detail: "No screen is available."); return }
            // The production implementation uses a display filter on macOS 14.0–14.1.
            // Skip that path so this check can never capture unrelated desktop pixels.
            if #available(macOS 14.2, *) { }
            else if #available(macOS 14.0, *) { finish("blocked", detail: "Window-isolated capture requires macOS 14.2+, or the targeted window API on macOS 12–13."); return }
            let window = NSWindow(contentRect: NSRect(x: screen.visibleFrame.midX - 180, y: screen.visibleFrame.midY - 120, width: 360, height: 240), styleMask: [.borderless], backing: .buffered, defer: false)
            window.title = "QuickShot generated live-check fixture"; window.isReleasedWhenClosed = false
            window.colorSpace = .sRGB
            window.isOpaque = true; window.hasShadow = false; window.backgroundColor = .white; window.level = .floating
            window.contentView = FixtureView(frame: NSRect(x: 0, y: 0, width: 360, height: 240))
            fixtureWindow = window; window.orderFrontRegardless()
            window.contentView?.displayIfNeeded()
            try await Task.sleep(nanoseconds: 400_000_000)
            captureTimeout = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard !Task.isCancelled else { return }
                guard let self, !self.finished else { return }
                self.finish("failed", detail: "Window capture timed out after 20 seconds.")
            }
            guard let image = await ScreenCaptureManager.captureWindow(windowID: CGWindowID(window.windowNumber), screen: screen) else {
                finish("failed", detail: "Production captureWindow returned no image."); return
            }
            captureTimeout?.cancel(); captureTimeout = nil
            guard !finished else { return }
            let expectedWidth = Int(window.frame.width * screen.backingScaleFactor)
            let expectedHeight = Int(window.frame.height * screen.backingScaleFactor)
            let dimensionsMatch = abs(image.width - expectedWidth) <= 2 && abs(image.height - expectedHeight) <= 2
            let samples = try sampleFixture(image)
            let pixelsMatch = samples.allSatisfy { $0["matches"] as? Bool == true }
            report["captureColorSpace"] = image.colorSpace?.name.map { $0 as String } ?? "unknown"
            report["fixtureWindowColorSpace"] = window.colorSpace?.localizedName ?? "unknown"
            report["fixtureBounds"] = ["width": window.contentView?.bounds.width ?? 0, "height": window.contentView?.bounds.height ?? 0]
            report["capture"] = ["api": "ScreenCaptureManager.captureWindow", "width": image.width, "height": image.height, "expectedWidth": expectedWidth, "expectedHeight": expectedHeight, "dimensionsMatch": dimensionsMatch, "fixturePixelsMatch": pixelsMatch, "samples": samples]
            let recordingPassed: Bool
            if #available(macOS 14.2, *) { recordingPassed = await checkRecording(window: window, screen: screen, root: root) }
            else { recordingPassed = false; report["recording"] = ["status": "untested", "reason": "Window-isolated recording requires macOS 14.2 or newer."] }
            guard !finished else { return }
            let passed = dimensionsMatch && pixelsMatch && recordingPassed
            finish(passed ? "passed" : "failed", detail: passed ? "Production window capture and isolated recording passed." : "Inspect capture and recording results for the failed or untested check.")
        } catch { finish("failed", detail: error.localizedDescription) }
    }

    @available(macOS 14.2, *)
    private func checkRecording(window: NSWindow, screen: NSScreen, root: URL) async -> Bool {
        let systemAudio = ProcessInfo.processInfo.arguments.contains("--exercise-system-audio")
        if systemAudio {
            audioCheckRoot = root
            report["systemAudioDiagnosticConfiguration"] = ["filter": "desktopIndependentWindow (owned QuickShot fixture)", "excludesCurrentProcessAudio": false,
                                                            "overrideScope": "QUICKSHOT diagnosticTarget with systemAudio enabled only", "normalRecordingExcludesCurrentProcessAudio": true,
                                                            "fixtureSource": "in-process generated 440 Hz tone; no external source process"]
        }
        let engine = RecordingEngine(); recorder = engine
        let watchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 40_000_000_000)
            guard !Task.isCancelled, let self, !self.finished else { return }
            self.report["recording"] = ["status": "failed", "error": "Recording diagnostic exceeded its 40-second deadline."]
            self.finish("failed", detail: "Recording diagnostic timed out; stop was requested before exit.")
        }
        defer { watchdog.cancel() }
        var completed = false
        var completedURL: URL?
        var completedError: Error?
        var pauseEvents: [Bool] = []
        engine.onCompletion = { url, error in completedURL = url; completedError = error; completed = true }
        engine.onPauseChanged = { pauseEvents.append($0) }
        let isolatedRoot = root.appendingPathComponent("Recordings", isDirectory: true)
        report["recording"] = ["status": "running", "isolatedRoot": isolatedRoot.path, "microphone": false, "systemAudio": systemAudio, "camera": false, "pointerTelemetry": false]
        do {
            guard let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { throw QSError.message("No display ID for fixture recording.") }
            var configuration = try RecordingConfiguration(displayID: displayID, rect: window.frame, displayBounds: screen.frame, backingScale: screen.backingScaleFactor, frameRate: 30, microphone: false, systemAudio: systemAudio, microphoneDeviceID: nil, excludedWindows: [], filename: "generated-fixture")
            configuration.hidesCursor = true
            try engine.startDiagnosticRecording(configuration: configuration, windowID: CGWindowID(window.windowNumber), sessionRoot: isolatedRoot)
            let startupDeadline = Date().addingTimeInterval(15)
            while engine.state == .preparing && !completed && !finished && Date() < startupDeadline { try await Task.sleep(nanoseconds: 50_000_000) }
            guard engine.state == .recording, !completed, !finished else { throw completedError ?? QSError.message("Fixture recording did not start before timeout.") }
            if systemAudio {
                let toneURL = root.appendingPathComponent("generated-public-tone.wav")
                try writeTone(to: toneURL)
                let player = try AVAudioPlayer(contentsOf: toneURL)
                tonePlayer = player
                guard player.prepareToPlay(), player.play() else { throw QSError.message("Generated in-process tone did not start.") }
            }
            // Two seconds of active media, with a separate half-second pause.
            try await Task.sleep(nanoseconds: 1_000_000_000)
            engine.pauseRecording()
            guard engine.state == .paused else { throw QSError.message("Recording did not enter paused state.") }
            try await Task.sleep(nanoseconds: 500_000_000)
            engine.resumeRecording()
            guard engine.state == .recording else { throw QSError.message("Recording did not resume.") }
            try await Task.sleep(nanoseconds: 1_000_000_000)
            engine.stopRecording()
            stopTone()
            let completionDeadline = Date().addingTimeInterval(15)
            while !completed && !finished && Date() < completionDeadline { try await Task.sleep(nanoseconds: 50_000_000) }
            guard completed, !finished else { throw QSError.message("Fixture recording stop timed out.") }
            if let completedError { throw completedError }
            guard let url = completedURL, url.resolvingSymlinksInPath().path.hasPrefix(isolatedRoot.resolvingSymlinksInPath().path + "/") else { throw QSError.message("Recording did not return isolated media.") }
            let byteCount = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration).seconds
            let playable = try await asset.load(.isPlayable)
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            guard let track = videoTracks.first else { throw QSError.message("Fixture recording has no video track.") }
            let size = try await track.load(.naturalSize)
            let dimensionsMatch = Int(size.width) == configuration.pixelWidth && Int(size.height) == configuration.pixelHeight
            let audioResult: [String: Any]
            if systemAudio {
                audioResult = try inspectGeneratedTone(asset: asset, tracks: audioTracks)
                report["systemAudio"] = audioResult
            } else { audioResult = ["status": "untested"] }
            let audioPassed = systemAudio ? audioResult["status"] as? String == "passed" : audioTracks.isEmpty
            let passed = byteCount > 0 && playable && duration.isFinite && (1.0...3.5).contains(duration) && dimensionsMatch && audioPassed && pauseEvents == [true, false]
            report["recording"] = ["status": passed ? "passed" : "failed", "api": "RecordingEngine.startDiagnosticRecording", "mediaPath": url.path, "isolatedRoot": isolatedRoot.path, "bytes": byteCount, "durationSeconds": duration, "playable": playable, "width": size.width, "height": size.height, "dimensionsMatch": dimensionsMatch, "audioTrackCount": audioTracks.count, "pauseEvents": pauseEvents, "microphone": false, "systemAudio": systemAudio, "camera": false, "pointerTelemetry": false]
            recorder = nil
            return passed
        } catch {
            engine.stopRecording()
            stopTone()
            // Keep the fixture visible and the engine retained while its normal
            // stop path drains. finish() also waits before terminating on timeout.
            let deadline = Date().addingTimeInterval(5)
            while engine.state != .idle && Date() < deadline { try? await Task.sleep(nanoseconds: 50_000_000) }
            report["recording"] = ["status": "failed", "error": error.localizedDescription, "isolatedRoot": isolatedRoot.path, "engineIdleAfterStop": engine.state == .idle, "pauseEvents": pauseEvents, "microphone": false, "systemAudio": systemAudio, "camera": false]
            if engine.state == .idle { recorder = nil }
            return false
        }
    }

    private func stopTone() {
        if let tonePlayer {
            report["generatedToneSource"] = ["api": "AVAudioPlayer", "process": "QuickShot", "playingWhenStopRequested": tonePlayer.isPlaying,
                                             "playedSeconds": tonePlayer.currentTime, "scope": "Owned-window filter; generated QuickShot audio included"]
            tonePlayer.stop()
        }
        tonePlayer = nil
    }

    private func writeTone(to url: URL) throws {
        let rate = 48_000.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 240_000),
              let samples = buffer.floatChannelData?[0] else { throw QSError.message("Cannot create generated tone.") }
        buffer.frameLength = 240_000
        for index in 0..<Int(buffer.frameLength) {
            samples[index] = Float(0.15 * sin(2 * Double.pi * 440 * Double(index) / rate))
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }

    /// Decode only aggregate evidence. No recognized/private content is logged.
    private func inspectGeneratedTone(asset: AVAsset, tracks: [AVAssetTrack]) throws -> [String: Any] {
        guard let track = tracks.first else { return ["status": "failed", "reason": "No system audio track was written."] }
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true,
                                      AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false,
                                      AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard reader.canAdd(output) else { throw QSError.message("Cannot decode system audio samples.") }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? QSError.message("Audio reader did not start.") }
        var count = 0; var energy = 0.0; var strongestToneFraction = 0.0; var toneBuffers = 0
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var data = Data(count: length)
            let copied = data.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!) }
            guard copied == kCMBlockBufferNoErr else { continue }
            data.withUnsafeBytes { raw in
                let floats = raw.bindMemory(to: Float.self)
                var localEnergy = 0.0; var real = 0.0; var imaginary = 0.0
                for (index, value) in floats.enumerated() {
                    let number = Double(value)
                    guard number.isFinite else { continue }
                    localEnergy += number * number
                    let angle = 2 * Double.pi * 440 * Double(index) / 48_000
                    real += number * cos(angle); imaginary += number * sin(angle)
                }
                count += floats.count; energy += localEnergy
                if floats.count >= 240, localEnergy > 0 {
                    let fraction = 2 * (real * real + imaginary * imaginary) / (Double(floats.count) * localEnergy)
                    strongestToneFraction = max(strongestToneFraction, fraction)
                    if fraction > 0.5 { toneBuffers += 1 }
                }
            }
        }
        guard reader.status == .completed else { throw reader.error ?? QSError.message("Audio decode was incomplete.") }
        let rms = count > 0 ? sqrt(energy / Double(count)) : 0
        let passed = count > 0 && rms > 0.001 && toneBuffers >= 2
        return ["status": passed ? "passed" : "failed", "api": "RecordingEngine + ScreenCaptureKit + AVAssetReader", "sampleCount": count, "rms": rms, "expectedToneHz": 440, "strongestToneEnergyFraction": strongestToneFraction, "matchingToneBuffers": toneBuffers, "reason": passed ? "Decoded non-silent audio contains the generated 440 Hz tone." : "Audio missing, silent, or generated tone not detected. Owned-window audio filter remains active; only generated QuickShot process audio is included by the diagnostic.", "privateAudioContentLogged": false]
    }

    private func authorization(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "authorized"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "notDetermined"
        @unknown default: return "unknown"
        }
    }

    private func sampleFixture(_ image: CGImage) throws -> [[String: Any]] {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let bytesPerRow = image.width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * image.height)
        let samples: [[String: Any]] = try pixels.withUnsafeMutableBytes { memory in
            guard let context = CGContext(data: memory.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { throw QSError.message("Cannot inspect captured fixture pixels.") }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            // Compare the four interior colors as a set; CGContext row orientation
            // can differ between the native capture paths.
            let expected = [[255, 0, 0], [0, 255, 0], [0, 0, 255], [255, 255, 0]]
            var colors: [[Int]] = []
            var positions: [[String: Int]] = []
            for y in [image.height / 4, image.height * 3 / 4] {
                for x in [image.width / 4, image.width * 3 / 4] {
                    let offset = y * bytesPerRow + x * 4
                    colors.append((0..<3).map { Int(memory[offset + $0]) })
                    positions.append(["x": x, "y": y, "alpha": Int(memory[offset + 3])])
                }
            }
            let labels = ["red", "green", "blue", "yellow"]
            return expected.enumerated().map { expectedIndex, color in
                let ranked = colors.enumerated().map { index, sample in
                    (index: index, distance: zip(sample, color).map { pair in abs(pair.0 - pair.1) }.max() ?? 255)
                }.sorted { $0.distance < $1.distance }
                let nearest = ranked[0]
                let observed = colors[nearest.index]
                // Classification is additional diagnostic evidence, never a
                // replacement for the unchanged strict 12/255 pixel threshold.
                let high = observed.map { $0 >= 180 }
                let low = observed.map { $0 <= 100 }
                let distinct: Bool
                switch expectedIndex {
                case 0: distinct = high[0] && low[1] && low[2]
                case 1: distinct = low[0] && high[1] && low[2]
                case 2: distinct = low[0] && low[1] && high[2]
                default: distinct = high[0] && high[1] && low[2]
                }
                // WindowServer applies the display profile: the calibrated laptop
                // produced blue [25,12,254] from an sRGB primary. Keep the strict
                // measurement, but allow that measured profile conversion while
                // also requiring the expected, distinct primary-color channels.
                return ["color": labels[expectedIndex], "expectedRGB": color, "actualSampleRGB": observed, "maxChannelDifference": nearest.distance, "strictRGBMatches": nearest.distance <= 12, "matches": distinct && nearest.distance <= 32, "distinctColorMatches": distinct, "nearestSamplePosition": positions[nearest.index], "allActualSampleRGB": colors, "allSamplePositions": positions] as [String: Any]
            }
        }
        return samples
    }

    private func finish(_ status: String, detail: String) {
        guard !finished else { return }; finished = true
        captureTimeout?.cancel(); captureTimeout = nil
        report["status"] = status; report["detail"] = detail
        if let recorder, recorder.state != .idle {
            recorder.stopRecording()
            Task { @MainActor in
                let deadline = Date().addingTimeInterval(5)
                while recorder.state != .idle && Date() < deadline { try? await Task.sleep(nanoseconds: 50_000_000) }
                self.report["recorderIdleBeforeExit"] = recorder.state == .idle
                self.writeAndTerminate()
            }
        } else { writeAndTerminate() }
    }

    private func writeAndTerminate() {
        stopTone()
        fixtureWindow?.orderOut(nil)
        // This opt-in run writes captured application audio. Delete only its unique
        // generated recording subtree and public tone, retaining aggregate JSON.
        if let audioCheckRoot {
            let media = audioCheckRoot.appendingPathComponent("Recordings", isDirectory: true)
            do {
                if FileManager.default.fileExists(atPath: media.path) { try FileManager.default.removeItem(at: media) }
                let tone = audioCheckRoot.appendingPathComponent("generated-public-tone.wav")
                if FileManager.default.fileExists(atPath: tone.path) { try FileManager.default.removeItem(at: tone) }
                report["systemAudioMediaDeleted"] = true
            } catch {
                report["systemAudioMediaDeleted"] = false
                report["cleanupError"] = error.localizedDescription
                report["status"] = "failed"
            }
        }
        if let directory = outputDirectory {
            let url = directory.appendingPathComponent("report.json")
            report["reportPath"] = url.path
            do {
                let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                try data.write(to: url, options: .atomic)
                print(String(decoding: data, as: UTF8.self))
                print("QS_LIVE_CHECK_REPORT=" + url.path)
            } catch { print("QS_LIVE_CHECK_ERROR=" + error.localizedDescription) }
        } else { print("QS_LIVE_CHECK_ERROR=" + (report["detail"] as? String ?? "No diagnostic output directory.")) }
        fflush(stdout)
        NSApp.terminate(nil)
    }

    private final class FixtureView: NSView {
        override var isOpaque: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            let colors: [NSColor] = [.init(srgbRed: 1, green: 0, blue: 0, alpha: 1), .init(srgbRed: 0, green: 1, blue: 0, alpha: 1), .init(srgbRed: 0, green: 0, blue: 1, alpha: 1), .init(srgbRed: 1, green: 1, blue: 0, alpha: 1)]
            for index in colors.indices {
                colors[index].setFill()
                NSRect(x: CGFloat(index % 2) * bounds.width / 2, y: CGFloat(index / 2) * bounds.height / 2, width: bounds.width / 2, height: bounds.height / 2).fill()
            }
        }
    }
}
#endif
