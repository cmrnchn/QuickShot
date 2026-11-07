import Cocoa

/// Compile into the generated com.cameroncohen.QuickShot.PasteDestination app.
@MainActor
final class PasteDestination: NSObject, NSApplicationDelegate, NSTextViewDelegate {
    private var window: NSWindow?
    private var expected = ""
    private var reportBoard: NSPasteboard?
    private var startup: [String: Any] = [:]
    private func diagnostic(_ stage: String) {
        startup["stage"] = stage
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("QSPasteDestinationStartup-\(ProcessInfo.processInfo.processIdentifier).json")
        if let data = try? JSONSerialization.data(withJSONObject: startup, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: url, options: .atomic) }
    }
    private let reportType = NSPasteboard.PasteboardType("com.cameroncohen.quickshot.paste-check-report")
    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let args = ProcessInfo.processInfo.arguments
            startup = ["argc": args.count, "textFlag": args.contains("--generated-text"), "reportFlag": args.contains("--report-pasteboard"), "validated": false]
            diagnostic("arguments")
            NSLog("QSPasteDestination startup argc=%d textFlag=%d reportFlag=%d", args.count, args.contains("--generated-text") ? 1 : 0, args.contains("--report-pasteboard") ? 1 : 0)
            func value(_ flag: String) -> String? {
                guard let index = args.firstIndex(of: flag), args.indices.contains(index + 1) else { return nil }
                return args[index + 1]
            }
            // A sandboxed parent's NSWorkspace launch may omit arguments. This
            // fixed board carries only generated UUID fixture configuration.
            let launchBoard = NSPasteboard(name: NSPasteboard.Name("com.cameroncohen.QuickShot.PasteCheck.GeneratedLaunch"))
            let launchData = launchBoard.data(forType: NSPasteboard.PasteboardType("com.cameroncohen.quickshot.paste-check-launch"))
            let launch = launchData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
            startup["generatedLaunchAvailable"] = !launch.isEmpty
            guard let expected = value("--generated-text") ?? launch["expected"], expected.hasPrefix("QuickShot generated paste fixture "),
                  UUID(uuidString: String(expected.dropFirst("QuickShot generated paste fixture ".count))) != nil,
                  let name = value("--report-pasteboard") ?? launch["reportBoard"], name.hasPrefix("com.cameroncohen.QuickShot.PasteCheck."),
                  UUID(uuidString: String(name.dropFirst("com.cameroncohen.QuickShot.PasteCheck.".count))) != nil else { throw NSError(domain: "PasteFixtureInvalidArguments", code: 2) }
            startup["validated"] = true; diagnostic("validated")
            NSLog("QSPasteDestination generated arguments validated")
            self.expected = expected
            reportBoard = NSPasteboard(name: NSPasteboard.Name(name))
            NSApp.setActivationPolicy(.regular)
            let edit = NSMenuItem(); edit.submenu = NSMenu(title: "Edit")
            edit.submenu?.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            let menu = NSMenu(); menu.addItem(edit); NSApp.mainMenu = menu
            let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 550, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
            window.title = "QuickShot generated paste destination"; window.isReleasedWhenClosed = false
            let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 550, height: 200)); text.isRichText = false; text.delegate = self
            window.contentView = text; self.window = window
            window.makeKeyAndOrderFront(nil); window.makeFirstResponder(text); NSApp.activate(ignoringOtherApps: true)
            diagnostic("windowReady")
            NSLog("QSPasteDestination window ready")
            publish(["ready": true, "pid": ProcessInfo.processInfo.processIdentifier])
            // A sandboxed parent cannot always send this helper a Quit Apple
            // event. The generated destination must also clean itself up.
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { NSApp.terminate(nil) }
        } catch {
            diagnostic("invalidArguments")
            NSLog("QSPasteDestination startup rejected generated arguments")
            FileHandle.standardError.write(Data("Paste destination startup failed: invalid generated fixture arguments.\n".utf8))
            NSApp.terminate(nil)
        }
    }
    func textDidChange(_ notification: Notification) {
        guard let text = notification.object as? NSTextView else { return }
        let matches = text.string == expected
        // Only the exact generated fixture may be persisted. Other input is never recorded.
        var report: [String: Any] = ["ready": true, "matches": matches, "actualTextDidChange": true]
        if matches { report["receivedText"] = expected }
        publish(report)
        if matches {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { NSApp.terminate(nil) }
        }
    }
    func applicationWillTerminate(_ notification: Notification) { diagnostic("terminated"); NSLog("QSPasteDestination terminating") }
    private func publish(_ report: [String: Any]) {
        guard let reportBoard, let data = try? JSONSerialization.data(withJSONObject: report) else { return }
        reportBoard.clearContents(); reportBoard.setData(data, forType: reportType)
    }
}
MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = PasteDestination()
    application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
}
