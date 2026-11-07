import Cocoa

// Disable "AutomaticAppKit" layer content format introduced in Big Sur.
// With automatic format, the window server's compositor applies ordered
// dithering to draw()-based layer content during compositing, which alters
// pixel values in solid-color areas. Setting this to false forces RGBA8
// format, giving pixel-perfect color reproduction — critical for a
// screenshot tool where captured colors must be exact.
UserDefaults.standard.set(false, forKey: "NSViewUsesAutomaticLayerBackingStores")

let app = NSApplication.shared
// main.swift always runs on the main thread. We use assumeIsolated on
// macOS 14+ (Swift 5.9 runtime) and fall back to an unchecked cast on
// older systems where the runtime doesn't enforce actor isolation.
let delegate: NSObject
#if QUICKSHOT
if ProcessInfo.processInfo.arguments.contains("--capture-mode-check") {
if #available(macOS 14.0, *) {
    delegate = MainActor.assumeIsolated { QSCaptureModeCheckDelegate() }
} else {
    delegate = unsafeBitCast(QSCaptureModeCheckDelegate.init as @convention(thin) @MainActor () -> QSCaptureModeCheckDelegate,
                             to: (@convention(thin) () -> QSCaptureModeCheckDelegate).self)()
}
} else if ProcessInfo.processInfo.arguments.contains("--window-check") {
if #available(macOS 14.0, *) {
    delegate = MainActor.assumeIsolated { QSWindowCheckDelegate() }
} else {
    delegate = unsafeBitCast(QSWindowCheckDelegate.init as @convention(thin) @MainActor () -> QSWindowCheckDelegate,
                             to: (@convention(thin) () -> QSWindowCheckDelegate).self)()
}
} else if ProcessInfo.processInfo.arguments.contains("--quickshot-script-check") {
if #available(macOS 14.0, *) {
    delegate = MainActor.assumeIsolated { QSScriptCheckDelegate() }
} else {
    delegate = unsafeBitCast(QSScriptCheckDelegate.init as @convention(thin) @MainActor () -> QSScriptCheckDelegate,
                             to: (@convention(thin) () -> QSScriptCheckDelegate).self)()
}
} else if ProcessInfo.processInfo.arguments.contains("--quickshot-interaction-check") {
if #available(macOS 14.0, *) {
    delegate = MainActor.assumeIsolated { QSInteractionCheckDelegate() }
} else {
    delegate = unsafeBitCast(
        QSInteractionCheckDelegate.init as @convention(thin) @MainActor () -> QSInteractionCheckDelegate,
        to: (@convention(thin) () -> QSInteractionCheckDelegate).self
    )()
}
} else if ProcessInfo.processInfo.arguments.contains("--quickshot-paste-check") {
if #available(macOS 14.0, *) {
    delegate = MainActor.assumeIsolated { QSPasteCheckDelegate() }
} else {
    delegate = unsafeBitCast(
        QSPasteCheckDelegate.init as @convention(thin) @MainActor () -> QSPasteCheckDelegate,
        to: (@convention(thin) () -> QSPasteCheckDelegate).self
    )()
}
} else if ProcessInfo.processInfo.arguments.contains("--quickshot-device-check") {
if #available(macOS 14.0, *) {
    delegate = MainActor.assumeIsolated { QSDeviceCheckDelegate() }
} else {
    delegate = unsafeBitCast(
        QSDeviceCheckDelegate.init as @convention(thin) @MainActor () -> QSDeviceCheckDelegate,
        to: (@convention(thin) () -> QSDeviceCheckDelegate).self
    )()
}
} else if ProcessInfo.processInfo.arguments.contains("--quickshot-feature-check") {
if #available(macOS 14.0, *) {
    delegate = MainActor.assumeIsolated { QSFeatureCheckDelegate() }
} else {
    delegate = unsafeBitCast(
        QSFeatureCheckDelegate.init as @convention(thin) @MainActor () -> QSFeatureCheckDelegate,
        to: (@convention(thin) () -> QSFeatureCheckDelegate).self
    )()
}
} else if ProcessInfo.processInfo.arguments.contains("--quickshot-live-check") {
if #available(macOS 14.0, *) {
    delegate = MainActor.assumeIsolated { QSLiveCheckDelegate() }
} else {
    delegate = unsafeBitCast(
        QSLiveCheckDelegate.init as @convention(thin) @MainActor () -> QSLiveCheckDelegate,
        to: (@convention(thin) () -> QSLiveCheckDelegate).self
    )()
}
} else if ProcessInfo.processInfo.arguments.contains("--quickshot-probe") {
if #available(macOS 14.0, *) {
    delegate = MainActor.assumeIsolated { QSProbeDelegate() }
} else {
    delegate = unsafeBitCast(
        QSProbeDelegate.init as @convention(thin) @MainActor () -> QSProbeDelegate,
        to: (@convention(thin) () -> QSProbeDelegate).self
    )()
}
} else {
if #available(macOS 14.0, *) {
    delegate = MainActor.assumeIsolated { AppDelegate() }
} else {
    delegate = unsafeBitCast(
        AppDelegate.init as @convention(thin) @MainActor () -> AppDelegate,
        to: (@convention(thin) () -> AppDelegate).self
    )()
}
}
#else
if #available(macOS 14.0, *) {
    delegate = MainActor.assumeIsolated { AppDelegate() }
} else {
    delegate = unsafeBitCast(
        AppDelegate.init as @convention(thin) @MainActor () -> AppDelegate,
        to: (@convention(thin) () -> AppDelegate).self
    )()
}
#endif
app.delegate = delegate as? NSApplicationDelegate
app.run()
