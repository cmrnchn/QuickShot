#if QUICKSHOT
import Cocoa
import ApplicationServices

/// Runs only through the explicit diagnostic entry point; normal startup is skipped.
@MainActor
final class QSPasteCheckDelegate: AppDelegate {
    private var finished = false
    private var watchdog: Task<Void, Never>?
    private var coordinator: QSCoordinator?
    private var helper: NSRunningApplication?
    private var root: URL?
    private var snapshot: [[NSPasteboard.PasteboardType: Data]] = []
    private var fixture = ""
    private var handshake: NSPasteboard?
    private var ownedChange: Int?
    private var events: [[String: Any]] = []
    private var result: [String: Any] = ["diagnostic": "quickshot-paste-check"]

    override func applicationDidFinishLaunching(_ notification: Notification) {
        watchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            guard !Task.isCancelled, let self, !self.finished else { return }
            self.result["status"] = "failed"; self.result["detail"] = "Paste check exceeded its 25-second deadline."
            self.finishCheck()
        }
        Task { @MainActor in await runCheck() }
    }
    override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { .terminateNow }
    override func applicationWillTerminate(_ notification: Notification) { }

    private func runCheck() async {
        do {
            guard AXIsProcessTrusted() else { throw QSError.message("Accessibility is required; no permission request was made.") }
            let args = ProcessInfo.processInfo.arguments
            guard let index = args.firstIndex(of: "--paste-destination-app"), args.indices.contains(index + 1) else { throw QSError.message("Missing generated destination app.") }
            let appURL = URL(fileURLWithPath: args[index + 1]).resolvingSymlinksInPath().standardizedFileURL
            let buildRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("build").resolvingSymlinksInPath().path + "/"
            let tempRoot = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/"
            let bundledHelper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Paste Destination.app").resolvingSymlinksInPath().standardizedFileURL
            guard appURL == bundledHelper || appURL.path.hasPrefix(buildRoot) || appURL.path.hasPrefix(tempRoot),
                  Bundle(url: appURL)?.bundleIdentifier == "com.cameroncohen.QuickShot.PasteDestination" else { throw QSError.message("Destination must be the generated helper in this app bundle, project build or temporary directory.") }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("QuickShotPasteCheck-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            root = directory
            fixture = "QuickShot generated paste fixture " + UUID().uuidString
            let privateName = "com.cameroncohen.QuickShot.PasteCheck." + UUID().uuidString
            let privateBoard = NSPasteboard(name: NSPasteboard.Name(privateName))
            handshake = privateBoard; privateBoard.clearContents()
            let pb = NSPasteboard.general
            let initialChange = pb.changeCount
            snapshot = try (pb.pasteboardItems ?? []).map { item in
                var values: [NSPasteboard.PasteboardType: Data] = [:]
                for type in item.types {
                    guard let data = item.data(forType: type) else { throw QSError.message("Clipboard type could not be preserved; paste check stopped.") }
                    values[type] = data
                }
                return values
            }
            guard pb.changeCount == initialChange else { throw QSError.message("Clipboard changed while preparing the check.") }
            let launchBoard = NSPasteboard(name: NSPasteboard.Name("com.cameroncohen.QuickShot.PasteCheck.GeneratedLaunch"))
            launchBoard.clearContents()
            launchBoard.setData(try JSONSerialization.data(withJSONObject: ["expected": fixture, "reportBoard": privateName]), forType: NSPasteboard.PasteboardType("com.cameroncohen.quickshot.paste-check-launch"))
            defer { launchBoard.releaseGlobally() }
            let config = NSWorkspace.OpenConfiguration(); config.arguments = ["--generated-text", fixture, "--report-pasteboard", privateName]; config.createsNewApplicationInstance = true
            helper = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
            guard let helper else { throw QSError.message("Destination did not launch.") }
            guard await waitFor({ self.readHandshake()["ready"] as? Bool == true }, seconds: 5) else { throw QSError.message("Generated destination did not complete its ready handshake.") }
            helper.activate(options: [.activateIgnoringOtherApps])
            guard await waitFor({ NSWorkspace.shared.frontmostApplication?.processIdentifier == helper.processIdentifier }, seconds: 5) else { throw QSError.message("Generated destination did not become frontmost.") }
            let local = QSCoordinator(directory: directory.appendingPathComponent("isolated-history"), pasteboard: pb)
            coordinator = local
            local.onStatus = { [weak self] message in
                let known = ["Copied text", "Copied; destination changed before paste.", "Copied. The original destination is unavailable; paste manually.", "Copied. No paste key is available in this keyboard layout; paste manually.", "Copied. Enable Accessibility for QuickShot to paste automatically, or press Cmd+V yourself."]
                self?.events.append(["event": "status", "message": known.contains(message) ? message : "other status"])
            } // Only fixed production status strings may enter this report.
            let item = try QSClipboardItem(text: fixture, source: "Generated paste check")
            local.items = [item]
            local.selected = item
            recordFocus("beforeShelf")
            local.showShelf()
            recordFocus("afterShelf")
            result["targetMatchesHelper"] = local.targetApp?.processIdentifier == helper.processIdentifier
            try await Task.sleep(nanoseconds: 300_000_000)
            // Preserve intervening user clipboard changes instead of overwriting them.
            guard pb.changeCount == initialChange else { throw QSError.message("Clipboard changed before the generated paste.") }
            recordFocus("beforePaste")
            guard let history = NSApp.windows.first(where: { $0.isVisible && $0.initialFirstResponder is QSClipboardShelfView }),
                  let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                               timestamp: 0, windowNumber: history.windowNumber, context: nil,
                                               characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) else {
                throw QSError.message("Production history did not present a focused shelf.")
            }
            history.sendEvent(enter)
            ownedChange = pb.changeCount
            recordFocus("immediatelyAfterPaste")
            try await Task.sleep(nanoseconds: 250_000_000)
            recordFocus("afterPasteGuard")
            let pasted = await waitFor({
                let json = self.readHandshake()
                return json["actualTextDidChange"] as? Bool == true && json["matches"] as? Bool == true && json["receivedText"] as? String == self.fixture
            }, seconds: 8)
            result["actualTextChangeMatched"] = pasted
            result["focusReturned"] = NSWorkspace.shared.frontmostApplication?.processIdentifier == helper.processIdentifier
            result["status"] = pasted && result["focusReturned"] as? Bool == true ? "passed" : "failed"
        } catch { result["status"] = "failed"; result["detail"] = error.localizedDescription }
        finishCheck()
    }

    private func readHandshake() -> [String: Any] {
        guard let data = handshake?.data(forType: NSPasteboard.PasteboardType("com.cameroncohen.quickshot.paste-check-report")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }

    private func recordFocus(_ event: String) {
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        events.append(["event": event, "frontmostIsHelper": pid == helper?.processIdentifier,
                       "frontmostIsQuickShot": pid == ProcessInfo.processInfo.processIdentifier,
                       "targetIsHelper": coordinator?.targetApp?.processIdentifier == helper?.processIdentifier,
                       "helperIsActive": helper?.isActive ?? false,
                       "helperTerminated": helper?.isTerminated ?? true,
                       "targetTerminated": coordinator?.targetApp?.isTerminated ?? true,
                       "ownPID": ProcessInfo.processInfo.processIdentifier,
                       "helperPID": helper?.processIdentifier ?? -1,
                       "targetPID": coordinator?.targetApp?.processIdentifier ?? -1,
                       "helperBundleMatches": helper?.bundleIdentifier == "com.cameroncohen.QuickShot.PasteDestination",
                       "activationPolicy": NSApp.activationPolicy().rawValue])
    }

    private func waitFor(_ predicate: () -> Bool, seconds: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { if predicate() { return true }; try? await Task.sleep(nanoseconds: 50_000_000) }
        return predicate()
    }

    private func finishCheck() {
        guard !finished else { return }; finished = true; watchdog?.cancel()
        let pb = NSPasteboard.general
        if let change = ownedChange, pb.changeCount == change,
           pb.string(forType: .string) == fixture,
           pb.string(forType: NSPasteboard.PasteboardType("com.cameroncohen.quickshot.derived")) == "derived" {
            let items = snapshot.map { values in
                let item = NSPasteboardItem(); for (type, data) in values { item.setData(data, forType: type) }; return item
            }
            pb.clearContents()
            let written = items.isEmpty || pb.writeObjects(items)
            let restored = (pb.pasteboardItems ?? []).map { item -> [NSPasteboard.PasteboardType: Data] in
                var values: [NSPasteboard.PasteboardType: Data] = [:]
                for type in item.types { values[type] = item.data(forType: type) }; return values
            }
            let verified = written && restored == snapshot
            result["clipboardRestored"] = verified
            if !verified { result["status"] = "failed" }
        } else { result["clipboardRestored"] = false; result["clipboardLeftUnchanged"] = true }
        snapshot.removeAll()
        NSApp.windows.forEach { $0.orderOut(nil) }
        result["helperTerminatedBeforeCleanup"] = helper?.isTerminated ?? true
        result["helperHandshake"] = readHandshake().filter { $0.key != "receivedText" }
        helper?.terminate()
        handshake?.releaseGlobally(); handshake = nil
        result["events"] = events
        result["accessibility"] = AXIsProcessTrusted()
        result["bundleID"] = Bundle.main.bundleIdentifier ?? "unknown"
        if let root {
            let url = root.appendingPathComponent("report.json")
            if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: url, options: .atomic)
                print(String(decoding: data, as: UTF8.self)); print("QS_PASTE_CHECK_REPORT=" + url.path)
            }
        } else { print("QS_PASTE_CHECK_ERROR=" + (result["detail"] as? String ?? "Diagnostic failed")) }
        fflush(stdout); NSApp.terminate(nil)
    }
}
#endif
