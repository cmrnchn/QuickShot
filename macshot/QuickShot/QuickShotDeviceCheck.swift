#if QUICKSHOT
import Cocoa
import AVFoundation
import Speech
import Translation

/// Explicit, local acceptance tool. With no additional flags this only reads
/// authorization and installed-model status; it never opens a capture device.
@MainActor
final class QSDeviceCheckDelegate: NSObject, NSApplicationDelegate {
    private var report: [String: Any] = [:]
    private var window: NSWindow?
    private var synthesizer: NSSpeechSynthesizer?
    private var outputURL: URL?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        Task { @MainActor in await run() }
    }

    private func run() async {
        let args = ProcessInfo.processInfo.arguments
        let exercise = args.contains("--exercise-devices")
        let request = args.contains("--request-device-permissions")
        report = ["diagnostic": "quickshot-device-check", "bundlePath": Bundle.main.bundleURL.path,
                  "mode": exercise ? "exercise" : "read-only", "permissionRequestsAllowed": request,
                  "privateMediaWritten": false, "uploads": false, "modelDownloadsRequested": false]
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("QuickShotDeviceCheck-" + UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            outputURL = root.appendingPathComponent("report.json")
            report["reportPath"] = outputURL!.path
        } catch { print("QS_DEVICE_CHECK_ERROR=" + error.localizedDescription); NSApp.terminate(nil); return }
        flush(stage: "before-permission-requests")
        if request {
            if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                flush(stage: "requesting-camera-permission")
                _ = await AVCaptureDevice.requestAccess(for: .video)
            }
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                flush(stage: "requesting-microphone-permission")
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            }
            if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                flush(stage: "requesting-speech-permission")
                _ = await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
                    SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
                }
            }
        }
        report["permissions"] = ["camera": String(describing: AVCaptureDevice.authorizationStatus(for: .video)),
                                  "microphone": String(describing: AVCaptureDevice.authorizationStatus(for: .audio)),
                                  "speech": String(describing: SFSpeechRecognizer.authorizationStatus())]
        // Permission dialogs intentionally have no deadline; once answered,
        // bound capture and framework work even if an OS callback never arrives.
        let watchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.synthesizer?.stopSpeaking()
            self.report["status"] = "failed"
            self.report["error"] = "Device checks exceeded 90 seconds after permission requests completed. Inspect the last stage; unfinished features are not passed."
            self.flush(stage: "timed-out")
            NSApp.terminate(nil)
        }
        defer { watchdog.cancel() }
        flush(stage: "checking-camera")
        report["camera"] = await checkCapture(.video, exercise: exercise)
        flush(stage: "checking-microphone")
        report["microphone"] = await checkCapture(.audio, exercise: exercise)
        flush(stage: "checking-captions")
        report["captions"] = await checkCaptions(exercise: exercise && args.contains("--exercise-captions"))
        flush(stage: "checking-translation")
        report["translation"] = await checkTranslation(exercise: exercise && args.contains("--exercise-translation"))
        if exercise && args.contains("--exercise-google-translation") {
            flush(stage: "checking-google-translation")
            report["googleTranslation"] = await checkGoogleTranslation()
        }
        report["systemAudio"] = ["status": "untested", "reason": "Requires a separate controlled sound source and a production isolated-window recording with systemAudio enabled. A video-only recording does not validate audio."]
        report["status"] = "completed-with-per-feature-results"
        flush(stage: "finished")
        window?.orderOut(nil)
        fflush(stdout); NSApp.terminate(nil)
    }

    private func flush(stage: String) {
        report["stage"] = stage
        do {
            let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            if let outputURL { try data.write(to: outputURL, options: .atomic) }
            print(String(decoding: data, as: UTF8.self))
            if let outputURL { print("QS_DEVICE_CHECK_REPORT=" + outputURL.path) }
            fflush(stdout)
        } catch { print("QS_DEVICE_CHECK_ERROR=" + error.localizedDescription); fflush(stdout) }
    }

    private func checkCapture(_ type: AVMediaType, exercise: Bool) async -> [String: Any] {
        guard exercise else { return ["status": "untested", "reason": "Pass --exercise-devices to open already-authorized devices."] }
        guard AVCaptureDevice.authorizationStatus(for: type) == .authorized else {
            return ["status": "blocked", "reason": "Device permission is not authorized; no implicit request."]
        }
        // Session work is kept off the main thread. Samples are counted and
        // immediately released; no image or audio file is created.
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let session = AVCaptureSession()
                let observer = QSDeviceSampleCounter()
                do {
                    guard let device = AVCaptureDevice.default(for: type) else { throw QSError.message("No capture device available.") }
                    let input = try AVCaptureDeviceInput(device: device)
                    guard session.canAddInput(input) else { throw QSError.message("Cannot add capture input.") }
                    session.addInput(input)
                    let queue = DispatchQueue(label: "QuickShot.device-check.samples")
                    let output: AVCaptureOutput
                    if type == .video {
                        let video = AVCaptureVideoDataOutput(); video.alwaysDiscardsLateVideoFrames = true
                        video.setSampleBufferDelegate(observer, queue: queue); output = video
                    } else {
                        let audio = AVCaptureAudioDataOutput(); audio.setSampleBufferDelegate(observer, queue: queue); output = audio
                    }
                    guard session.canAddOutput(output) else { throw QSError.message("Cannot add capture output.") }
                    session.addOutput(output); session.startRunning()
                    Thread.sleep(forTimeInterval: 2)
                    session.stopRunning()
                    let result = queue.sync { observer.result(video: type == .video) }
                    continuation.resume(returning: result)
                } catch {
                    session.stopRunning()
                    continuation.resume(returning: ["status": "failed", "error": error.localizedDescription])
                }
            }
        }
    }

    private func checkCaptions(exercise: Bool) async -> [String: Any] {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            return ["status": "blocked", "reason": "Speech permission is not authorized; transcription was not invoked."]
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            return ["status": "blocked", "reason": "On-device recognizer for current locale is unavailable."]
        }
        guard exercise else { return ["status": "untested", "reason": "Pass --exercise-devices --exercise-captions to transcribe generated English speech using production code."] }
        guard Locale.current.languageCode == "en" else {
            return ["status": "blocked", "reason": "Generated fixture is English but production caption recognizer uses current locale."]
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("QuickShotGeneratedSpeech-" + UUID().uuidString)
        var diagnostics: [String: Any] = ["locale": Locale.current.identifier, "recognizerAvailable": recognizer.isAvailable,
                                          "supportsOnDeviceRecognition": recognizer.supportsOnDeviceRecognition]
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appendingPathComponent("public-fixture.aiff")
            // availableVoices begins with novelty voices such as Albert. Prefer
            // installed natural English voices instead of alphabetical order.
            let voices = NSSpeechSynthesizer.availableVoices.filter {
                (NSSpeechSynthesizer.attributes(forVoice: $0)[.localeIdentifier] as? String)?.hasPrefix("en") == true
            }
            let preferred = ["Samantha", "Alex", "Daniel", "Karen", "Moira", "Fred"]
            let voice = preferred.compactMap { name in voices.first {
                (NSSpeechSynthesizer.attributes(forVoice: $0)[.name] as? String)?.hasPrefix(name) == true
            } }.first ?? voices.first
            guard let voice,
                  let synth = NSSpeechSynthesizer(voice: voice) else {
                return ["status": "blocked", "reason": "No installed English synthesis voice; no voice download requested."]
            }
            synthesizer = synth
            synth.rate = 150
            let completion = QSFixtureSpeechCompletion(); synth.delegate = completion
            let fixture = "This is a local caption test. The blue square is beside the green circle. The blue square is beside the green circle. The test is complete."
            diagnostics["voiceID"] = voice.rawValue
            diagnostics["voiceName"] = NSSpeechSynthesizer.attributes(forVoice: voice)[.name] as? String ?? "unknown"
            diagnostics["rateWordsPerMinute"] = synth.rate
            diagnostics["fixtureText"] = fixture
            guard synth.startSpeaking(fixture, to: url) else { throw QSError.message("Speech synthesis failed to start.") }
            let deadline = Date().addingTimeInterval(30)
            while completion.success == nil && Date() < deadline { try await Task.sleep(nanoseconds: 100_000_000) }
            guard completion.success == true else { synth.stopSpeaking(); throw QSError.message("Generated speech did not finish successfully before timeout.") }
            synthesizer = nil
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration).seconds
            diagnostics["durationSeconds"] = duration
            diagnostics["synthesisCompleted"] = true
            guard duration.isFinite, (8...25).contains(duration) else { throw QSError.message("Generated speech duration is outside its expected 8–25 second range.") }
            let words = try await VideoCaptionTranscriber.transcribe(asset: asset, lease: TemporaryMediaLease(url: url))
            let text = words.map(\.text).joined(separator: " ").lowercased()
            let expected = ["blue", "square", "green", "circle"]
            let matched = expected.filter { text.contains($0) }
            return ["status": matched.count == expected.count ? "passed" : "failed", "api": "VideoCaptionTranscriber.transcribe", "wordCount": words.count, "expectedKeywords": expected, "matchedKeywords": matched, "transcript": text, "generatedFixture": true, "fixtureDiagnostics": diagnostics]
        } catch { return ["status": "failed", "error": error.localizedDescription, "fixtureDiagnostics": diagnostics] }
    }

    private func checkTranslation(exercise: Bool) async -> [String: Any] {
        guard #available(macOS 15.0, *) else { return ["status": "blocked", "reason": "Apple Translation requires macOS 15."] }
        let status = await LanguageAvailability().status(from: Locale.Language(identifier: "en"), to: Locale.Language(identifier: "es"))
        guard status == .installed else { return ["status": "blocked", "reason": "English-Spanish language pair is not installed; no download requested.", "availability": String(describing: status)] }
        guard exercise else { return ["status": "untested", "reason": "Installed pair found; pass --exercise-devices --exercise-translation to translate public fixture."] }
        // Calling the bridge directly fixes the provider to Apple without
        // changing the user's persisted translation-provider preference.
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: [], backing: .buffered, defer: false)
        host.contentView = NSView(); host.isReleasedWhenClosed = false; window = host
        return await withCheckedContinuation { continuation in
            TranslationBridge.shared.translate(texts: ["The blue square is beside the green circle."], configuration: TranslationSession.Configuration(source: Locale.Language(identifier: "en"), target: Locale.Language(identifier: "es"))) { result in
                switch result {
                case .success(let strings):
                    let text = strings.joined(separator: " ").lowercased()
                    let passed = text.contains("azul") && text.contains("verde") && text != "the blue square is beside the green circle."
                    continuation.resume(returning: ["status": passed ? "passed" : "failed", "api": "TranslationBridge.translate", "generatedPublicText": true, "result": strings])
                case .failure(let error): continuation.resume(returning: ["status": "failed", "error": error.localizedDescription])
                }
            }
        }
    }

    private func checkGoogleTranslation() async -> [String: Any] {
        #if OFFLINE
        return ["status": "blocked", "reason": "Google translation is excluded from the offline variant."]
        #else
        guard TranslationService.provider == .google else {
            return ["status": "blocked", "reason": "Configured provider is Apple; diagnostic does not change persisted preferences."]
        }
        return await withCheckedContinuation { continuation in
            TranslationService.translateBatch(texts: ["The blue square is beside the green circle."], targetLang: "es") { result in
                switch result {
                case .success(let strings):
                    let text = strings.joined(separator: " ").lowercased()
                    let passed = text.contains("azul") && text.contains("verde")
                    continuation.resume(returning: ["status": passed ? "passed" : "failed", "api": "TranslationService.translateBatch", "provider": "google", "generatedPublicText": true, "result": strings])
                case .failure(let error): continuation.resume(returning: ["status": "failed", "error": error.localizedDescription])
                }
            }
        }
        #endif
    }
}

@MainActor
private final class QSFixtureSpeechCompletion: NSObject, NSSpeechSynthesizerDelegate {
    var success: Bool?
    func speechSynthesizer(_ sender: NSSpeechSynthesizer, didFinishSpeaking finishedSpeaking: Bool) {
        success = finishedSpeaking
    }
}

/// All properties are confined to the serial sample queue.
private final class QSDeviceSampleCounter: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    private var buffers = 0
    private var samples = 0
    private var width = 0
    private var height = 0
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard CMSampleBufferDataIsReady(sampleBuffer), CMSampleBufferGetNumSamples(sampleBuffer) > 0 else { return }
        buffers += 1; samples += CMSampleBufferGetNumSamples(sampleBuffer)
        if let image = CMSampleBufferGetImageBuffer(sampleBuffer) { width = CVPixelBufferGetWidth(image); height = CVPixelBufferGetHeight(image) }
    }
    func result(video: Bool) -> [String: Any] {
        let passed = buffers > 0 && samples > 0 && (!video || (width > 0 && height > 0))
        return ["status": passed ? "passed" : "failed", "api": "AVCaptureSession", "buffers": buffers, "samples": samples, "width": width, "height": height, "privateMediaWritten": false, "limitation": "Validates live input delivery; does not validate recorder integration or audible speech quality."]
    }
}
#endif
