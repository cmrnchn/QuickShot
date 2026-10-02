# QuickShot: merging macshot and Clipbara

Date: 2026-10-02
Status: design approved in chat, written spec pending review

## Goal

One macOS menu bar app, **QuickShot**, with every macshot feature (capture, annotation, OCR, scroll capture, recording, history, pins) plus every Clipbara feature (clipboard history, pinboards, sensitive-item encryption, ⇧⌘V panel, Quick Access with search). It replaces both apps on Cameron's Mac. Success means:

- Both apps can be uninstalled without losing screenshot history, recordings, clipboard history, or settings.
- Future macshot releases can still be merged in from upstream with small, predictable conflicts.

## Decisions (from the brainstorm)

| Question | Decision |
|---|---|
| Which codebase is the base | macshot (about 61k lines, AppKit) is the base. Clipbara (about 7k lines) becomes a module. |
| Name / identity | New: **QuickShot**, bundle ID `com.cameroncohen.QuickShot` |
| Upstream | Keep syncing with sw33tlie/macshot. Clipbara code stays isolated so merges stay easy. |
| License | Both are GPL-3.0. Keep both LICENSE files and copyright notices. Remove the macshot name and icon (GPL covers code, not trademarks). |

## Repository

- Location: `~/Developer/projects/QuickShot`, a full clone of `https://github.com/sw33tlie/macshot`.
- Remote `upstream` points to sw33tlie/macshot. Branch `main` starts at tag `v4.4.0-beta.4`, the version installed today. Branch `upstream-main` tracks upstream (currently at beta.5).
- No GitHub remote until Cameron approves creating one.
- The build uses macshot's checked-in `macshot.xcodeproj` (file-system-synchronized groups). Clipbara's xcodegen setup is not carried over.
- A new `CLAUDE.md` section documents the QuickShot build, run, and upstream-merge steps. macshot's existing CLAUDE.md/AGENTS.md stay, for upstream parity.

## Architecture

### ClipboardKit package

- `Packages/ClipboardKit/` is a local Swift package:
  - `swift-tools-version: 6.0`, platform `.macOS(.v14)`, strict concurrency.
  - Depends on `KeyboardShortcuts`.
  - Resources (Clipbara's asset catalog) are served through `Bundle.module`.
- Contents: everything under `~/Clipbara/Clipbara/` **except** the parts listed below. The source is taken from the current working tree, including the uncommitted 30-item Quick Access, search, `ClipboardCardView` and `ImageSplitter` changes.

| Removed piece | Replaced by |
|---|---|
| `ClipbaraApp.swift` (`@main`, `MenuBarExtra`, `Settings {}` scene) | `ClipboardKit.start()` and windows hosted in AppKit |
| `UpdaterService.swift` / `CheckForUpdatesViewModel` | macshot's single Sparkle updater |
| `ScreenshotManager.swift` and the `captureScreenshot` hotkey | macshot capture |
| `MenuBarContentView`'s `openSettings` / `CheckForUpdates` / Quit rows | The QuickShot status menu |

- Public API, all `@MainActor`:
  - `ClipboardKit.start()`: builds the `ModelContainer` (the same store-recovery logic as `ClipbaraApp`), creates `AppState`, starts the monitor, registers the ⇧⌘V and ⇧⌘⌫ hotkeys, applies the theme, and runs onboarding if needed.
  - `ClipboardKit.save()`: called from `applicationWillTerminate` and on resign-active.
  - `ClipboardKit.togglePanel()`
  - `ClipboardKit.showQuickAccess(relativeTo: NSStatusBarButton)`: opens an `NSPopover` with the 30-item tile strip and search field. This has to be a popover: a text field inside an `NSMenuItem.view` doesn't get keystrokes reliably.
  - `ClipboardKit.makeSettingsViewController() -> NSViewController`: Clipbara's `SettingsView` in an `NSHostingController`.
  - `ClipboardKit.noteCaptureCopied(historyEntryID: UUID?)`: see the capture bridge below.
- Store location: unchanged relative to the container (`StoreManager.resolveStoreURL()`). Under the new bundle ID, that resolves inside `~/Library/Containers/com.cameroncohen.QuickShot/`.

### Hooks into macshot files

These are the only edits to upstream files. Each hook is marked `// QuickShot:` so upstream merges are easy to review.

1. **`AppDelegate.applicationDidFinishLaunching`:** call `ClipboardKit.start()`. If launched with `--migration-prepare`, create the container directories and terminate before any UI appears. **`applicationWillTerminate`:** call `ClipboardKit.save()`.
2. **`AppDelegate.rebuildStatusBarMenu`:** add a section with "Quick Access…", "Clipboard History ⇧⌘V" and "Clipboard Settings…".
3. **`SettingsWindowController`:** add a "Clipboard" tab built from `ClipboardKit.makeSettingsViewController()`.
4. **`ImageEncoder.copyToClipboard`:**
   - Call `ClipboardKit.noteCaptureCopied(historyEntryID:)` immediately before the pasteboard write.
   - Add a marker pasteboard type (`com.cameroncohen.quickshot.capture`) to the write.
5. **`ScreenshotHistory.add` and `updateEntry`:** post `ClipboardKit.captureHistoryDidChange(id:)` so clipboard items can link to the history entry, and refresh if it is re-edited.
6. **Project settings** (`project.pbxproj`, `Info.plist`, entitlements, assets):
   - **Name and icon:** product name, bundle ID, display name, and the AppIcon and StatusBarIcon assets.
   - **Deployment target:** raised from 12.3 to 14.0 in four places. This is a known recurring merge conflict.
   - **Updates:** Sparkle `SUFeedURL` and `SUPublicEDKey` are replaced by QuickShot's own. Until a feed exists, `SUEnableAutomaticChecks` is false and the feed URL is blank, so QuickShot can never update into stock macshot.
   - **Entitlements:** the union of both apps' sets. Adds `automation.apple-events` (Clipbara's paste) to macshot's set.
   - **Package:** a local package reference to `ClipboardKit`.

Variant: build the **normal** (non-`OFFLINE`) variant, which keeps the upload integrations. The offline variant is not maintained for QuickShot.

### Capture → clipboard-history bridge

- **Monitor:** Clipbara's `ClipboardMonitor` keeps watching `NSPasteboard.general`. It already handles the frontmost-app filters and `skipNextChange`.
- **Detecting a capture:** if the pasteboard change carries the QuickShot capture marker, the item is saved as `sourceType = .screenshot` and `contentType = .image`. It also gets `captureHistoryID`, the UUID that `noteCaptureCopied` stored in the last 2 seconds (or nil).
- **New `ClipboardItem` field:**
  - `var captureHistoryID: UUID? = nil`. It is optional, so SwiftData migrates it automatically.
  - No `#Unique` or `#Index`, which are macOS 15 only.
- **UI:** screenshot cards whose `captureHistoryID` resolves get an **Edit** action. It opens macshot's detached editor with `ScreenshotHistory.shared.loadEditableCapture(for:)`, so annotations stay editable.
- **Old screenshot path removed:** Clipbara's `ScreenshotManager` capture (Ctrl+⌘+S via `screencapture`) goes away. Existing `.screenshot` items stay readable.

### Hotkeys

The two apps' hotkeys don't collide.

| Source | Shortcuts | Mechanism |
|---|---|---|
| macshot (from current prefs) | ⌥S capture, ⌥W full screen, ⌥Q quick capture, ⌥T OCR, ⌥H history | Carbon |
| ClipboardKit | ⇧⌘V panel, ⇧⌘⌫ clear | KeyboardShortcuts |

Both mechanisms can coexist.

## Data migration (`scripts/migrate-to-quickshot.sh`)

Runs once, from Terminal, before QuickShot's first launch. Both source apps must be quit.

1. **Backup:** tars both source containers to `~/Desktop/quickshot-migration-backup-<date>.tgz` first. Sources are only ever read.
2. **macshot:** copies `Application Support/com.sw33tlie.macshot/{history,Recordings}` to QuickShot's container under the same relative path. It also copies the settings plist into the `com.cameroncohen.QuickShot` defaults domain with `defaults import`.
3. **Clipbara:** copies the SwiftData store files (`.store`, `-wal`, `-shm`) to the path `StoreManager.resolveStoreURL()` produces under QuickShot's container.
4. **Encryption key:**
   - Reads Clipbara's sensitive-item key from the Keychain (`security find-generic-password`). macOS asks Cameron to allow this once.
   - Writes the key under the service and account QuickShot will look up.
   - If this fails, the script says so. Encrypted items will then show as unreadable and can be deleted; all other items are unaffected.
5. **Container:** QuickShot's container doesn't exist until first launch. The script launches QuickShot once with `--migration-prepare`, which creates the container and exits, then copies the data in.
6. **Things the script can't carry:**
   - The security-scoped bookmark for the save folder (pick it again in Settings).
   - Screen Recording and Accessibility permissions (grant again).
   - Login item (re-add).
   - The script prints these as a checklist at the end.
7. **Verification:**
   - Counts history entries, recordings and clipboard items before and after, and prints both.
   - Dry-run mode (`--dry-run`) runs against copies in a temp directory. It is used first.

## Phases (each one ends with a working app)

1. **Rebranded fork:**
   - Applies the name, icon, bundle ID and Sparkle changes, then builds and runs as QuickShot.
   - Trial merge of `upstream-main` (beta.5) into a throwaway branch, to confirm conflicts stay limited to the expected files.
2. **ClipboardKit:** package created and Clipbara sources moved in, with the lifecycle replaced. The clipboard panel, Quick Access popover, settings tab and hotkeys work inside QuickShot.
3. **Capture bridge:** the marker type, `captureHistoryID`, and the Edit action.
4. **Migration script:** dry run against copies, then the real run.
5. **Release:**
   - Release build, ad-hoc signed inside-out (Sparkle XPC services, then the framework, then the app), installed to `/Applications`.
   - Cameron quits macshot and Clipbara, then uninstalls them after a trial period.

## Testing

- **Tests carried over:** macshot's `macshotTests` must stay green after every phase. Clipbara's existing unit tests move into a `ClipboardKitTests` package test target.
- **New unit tests:**
  - Marker detection maps to `.screenshot` plus `captureHistoryID`.
  - The 2-second `noteCaptureCopied` window, including expiry.
  - `captureHistoryID` migration on an existing store fixture.
  - Migration script dry-run counts.
- **Manual checks per phase:**
  - Capture, then confirm the item appears in clipboard history.
  - Edit from clipboard history and confirm the annotations are still editable.
  - Search in Quick Access.
  - ⇧⌘V paste.
  - Sensitive item encryption round trip.
  - Upstream trial merge.

## Risks

- **The deployment-target bump conflicts on every upstream merge.** It is small and mechanical.
- **Upstream may refactor `AppDelegate`, `ImageEncoder` or `ScreenshotHistory` hook points.** The hooks are one-liners marked `// QuickShot:` so they can be re-applied by hand.
- **Clipbara (Swift 6 strict) and macshot (Swift 5) mix only at the package boundary.** The public API is `@MainActor` and takes only `Sendable`/AppKit types.
- **The Keychain key transfer may be denied.** Fallback: encrypted items are lost, everything else is kept.

## Out of scope

- Merging the two history UIs into one. macshot's capture history overlay stays, and the clipboard history links to it.
- The Mac App Store variant, the offline variant, and the Homebrew cask.
- A public QuickShot release feed. Sparkle is disabled until Cameron sets one up.
