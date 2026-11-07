#if QUICKSHOT
import Cocoa

/// Opens only a generated script workspace. Review, folder selection and
/// Terminal handoff remain the same real UI actions as the product.
@MainActor
final class QSScriptCheckDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: QSCoordinator?
    private var workspace: QSWindowController?
    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            NSApp.setActivationPolicy(.regular)
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("QuickShotScriptCheck-" + UUID().uuidString)
            let pb = NSPasteboard(name: NSPasteboard.Name("QuickShotScriptCheck-" + UUID().uuidString))
            let c = QSCoordinator(directory: root.appendingPathComponent("isolated-history"), pasteboard: pb)
            coordinator = c
            let source = """
            #!/bin/zsh
            result='/Users/cameroncohen/Developer/projects/QuickShot/build/script-acceptance-working/terminal-result.txt'
            if [[ "$#" -eq 2 && "$1" == 'two words' && "$2" == "quote'check" ]]; then
              printf '%s\\n' 'QUICKSHOT_TERMINAL_HANDOFF_PASS' > "$result" || exit 2
              printf '%s\\n' 'QUICKSHOT_TERMINAL_HANDOFF_PASS'
            else
              printf '%s\\n' 'QUICKSHOT_TERMINAL_HANDOFF_FAIL' > "$result" || exit 2
              printf '%s\\n' 'QUICKSHOT_TERMINAL_HANDOFF_FAIL'
              exit 1
            fi
            """ + "\n"
            var item = try QSClipboardItem(text: source, source: "Generated Terminal acceptance fixture")
            item.kind = .script
            c.selected = item
            let window = QSWindowController(coordinator: c); workspace = window
            _ = window.showScript(item)
            window.window?.title = "QuickShot generated script acceptance"
            window.showWindow(nil); window.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            print("QS_SCRIPT_CHECK_READY: use arguments [\"two words\",\"quote'check\"], choose generated working/export folders, then review the displayed script.")
            fflush(stdout)
        } catch { print("QS_SCRIPT_CHECK_ERROR=" + error.localizedDescription); NSApp.terminate(nil) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
#endif
