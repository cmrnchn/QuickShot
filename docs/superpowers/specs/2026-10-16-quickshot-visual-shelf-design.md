# QuickShot visual shelf and content actions

Date: 2026-10-16
Status: written design for review; visual direction approved, implementation requested.

## Intent and agreed experience

Cameron wants one native macOS app combining macshot's capture/editor capabilities with Paste-style clipboard history and actions determined by copied content. The selected direction is Visual shelf. The approved expanded mockup shows a persistent shelf under screenshot editing, script actions, and custom workflows. Copying remains immediate; a subtle dismissible prompt offers actions, and a shortcut opens the full interface. The requested scope includes scripts, images, text, URLs, JSON, and user-defined workflows.

Visual reference: `/Users/cameroncohen/.codex/visualizations/2026/10/10/01a1236c-7020-7641-83db-3ec833334525/quickshot-expanded.html`. This is a simulated design reference, not an existing implementation.

This document supersedes the older Clipbara merge proposal for this delivery. No external app's history, encryption key, or settings are migrated. The existing repository provides macshot capture/editor/history; the new clipboard/workflow services will be native AppKit components in this repository. The earlier proposal's separate history UIs do not match the now-approved unified shelf.

## Implementation choices made by the builder

- Swift and AppKit, using the existing Xcode project and macOS 12.3 deployment target; no webview product UI, SwiftData, or Clipbara dependency.
- A separate QuickShot scheme/configuration, display name QuickShot and bundle identity `com.cameroncohen.QuickShot`. Stock macshot configurations remain available. QuickShot automatic updates are disabled until it has a dedicated feed.
- Preserve sandboxing. Script execution opens a reviewed script in Terminal; it is not a subprocess with unrestricted access inside the sandboxed app. The review panel explicitly explains that Terminal runs with the user's normal account access, outside QuickShot's sandbox.
- Keep current annotations, OCR, capture history, recordings, uploads and editor save behavior. New integrations are small, marked `// QuickShot:` where they touch upstream files.
- Deliver a local build for testing. No public release, app deletion, installation over another app, or data migration is part of this task.

## Clipboard and history

A main-actor monitor samples pasteboard changeCount about every 0.5 seconds while enabled. Snapshot text and supported image representations, source application metadata, timestamp, and content type. Check changeCount before and after reading; discard inconsistent snapshots. Capture file URLs only as references, never read arbitrary referenced files automatically. Ignore transient/concealed pasteboard markers and excluded apps; monitoring can be paused, and exclusions are configurable. Do not upload clipboard content.

Store text/image payloads and a lenient versioned JSON index in QuickShot Application Support through a serial worker. Preferences use UserDefaults. Index publication is atomic; payloads must exist before entries become visible. Surface disk errors. Content hashes deduplicate equivalent data; repeat copies update recency without removing pinned state. Suggested initial limits: 500 unpinned entries, 250 MiB unpinned payloads, 1 MiB per text item, 32 MiB per encoded image; oversize items remain on the system clipboard and are visibly reported as skipped. Pinned items are exempt from automatic retention and their storage size is visible. Corrupt indexes do not authorize orphan deletion. Quit drains pending writes.

QuickShot-generated clipboard writes carry a private marker or tracked change count so transformations do not cause prompt loops. Ordinary captures copied by QuickShot still appear once in the shelf. A capture-history identifier links screenshots to their existing editable record. Missing editable history falls back to the flattened image, never partial raw content that omits redactions. Monitor installation does not replace the user's clipboard or read it in test fixtures.

Classification is local and conservative: valid JSON, URL, shell/python shebang, recognizable script syntax, ordinary text, image, file reference. Ambiguous text remains text but can be manually treated as a script. No classifier executes content. Secrets in ordinary text cannot be reliably detected; the app's first-use explanation makes local retention and exclusions explicit.

## Shelf, prompts and pasting

The menu bar includes Open QuickShot and Clipboard History. Default shelf shortcut is Cmd+Shift+V, using existing Carbon hotkey infrastructure with a configurable slot and collision reporting. The window includes source/type cards, search, Recent/Pinned collections, selection, Copy/Paste, and context actions. Arrow keys select; Return pastes when available; Escape dismisses and returns focus.

Keep the shelf mounted below the active workspace, including the reused screenshot editor. Window resizing uses Auto Layout and scroll views rather than shrinking labels beyond legibility. Preserve neutral colors and compact controls from the selected design; upstream overlay tools remain dark as required by CLAUDE.md. Native SF Symbols replace mockup icons.

Newly copied recognized items get a nonactivating prompt, one at a time, with a five-second dismiss timer paused during interaction. Normal copying is never blocked. Actions operate on the prompt's immutable item, even if the clipboard changes meanwhile. Prompt settings include enabled/disabled and content types. Dismissing a prompt does not delete history.

Paste first writes the selected content, restores the originally active app, then sends Cmd+V only if Accessibility permission is present and the intended target is still available. Request permission only when Paste is first invoked. Otherwise copy successfully and show instructions to paste manually. Never send paste into QuickShot or guess another target. Preserve rich text through existing sanitization where supported; plain text actions deliberately remove formatting. Screenshot pasteboards contain PNG/TIFF image bytes, never sandbox-only screenshot file URLs.

## Screenshot workspace

Reuse EditorView, annotation handlers, undo, crop, zoom, original/edit state, and image output services; compose an editor host above the shelf without forking rendering behavior. Connect actual capture, image import from the clipboard, annotation, solid redaction/blur/pixelation, OCR results, save and copy. OCR and detection run off the main actor with stale-result cancellation. Edits stay associated with a capture revision; saves snapshot image and annotations together. Original captures are retained by the existing history system.

The mockup's illustration and sample output are not shipped as user data. The live workspace uses real captured/selected images, real editable annotations, and real OCR output. Redaction and OCR workflows use the composed edited image so covered text is not accidentally extracted from an underlying original.

## Script actions

Script workspace uses ScopedUndoTextView for editable content, displays language, original content, interpreter, arguments and working directory, and offers Copy, Restore original, Save, Pin, and Review & Run. Saving uses a user-selected location, sanitized filename and atomic write. Edits create a derived version while the original clipboard item remains available.

Review includes the exact immutable script, executable/interpreter selection and argument list. Edits to any execution input invalidate review. Interpreter defaults come from recognized shebangs or manual selection; unknown paths require choosing a trusted executable. Never evaluate interpreter or argument fields as shell fragments. Working directory is chosen with a folder panel, not inferred from arbitrary copied content.

Run requires a separate reviewed confirmation for every execution. Export the immutable reviewed script to a user-selected durable file, then open a safely generated launcher in Terminal using NSWorkspace. Do not use AppleScript automation or disable sandboxing. The launcher quotes file paths and passes argument tokens literally; it sets the chosen working directory and invokes the selected interpreter. Scripts remain available after closing QuickShot. Terminal displays stdout, stderr, and exit status; QuickShot reports handoff success, not completion it cannot observe. This is a deliberate implementation difference from the mockup's simulated embedded Output panel. Cancellation of dialogs executes nothing. No automatic script execution on copy or through workflows.

## Built-in content actions

Text: copy original/plain, edit, trim, normalize line endings, case transformations, save snippet and pin. URLs: copy, open via NSWorkspace after validating http/https, save/pin. Other schemes require explicit review. JSON: local parse, validation error location where available, formatting and save .json; preserve original text. Images: copy, save, edit, OCR, redact and resize. File references: copy reference, reveal in Finder or explicitly choose a file to open; show access errors.

## Custom workflows

Persist named workflows with UUID, accepted content type, placement (action menu or prompt plus menu), ordered typed steps and step settings. UI supports creation, edit, reorder, removal, saving and selection from the shelf. Seed useful editable presets: Share a clean capture, Keep a useful script, Clean up JSON.

Supported initial step registry: validate/format JSON; text transformations; OCR; redact selected pattern categories on image; resize with aspect ratio; save text/image/script to a bookmarked folder; copy content; copy saved path; open a resulting file/URL with explicit invocation. Custom means user-composable pipelines of these concrete operations, not arbitrary plugin code. Users can save a script workflow that opens script review; it always pauses for fresh execution review and does not run itself.

Each step declares input/output kinds. Reject incompatible chains before saving/running, and provide specific errors. Workflow execution snapshots the selected item and configuration. Preview runs pure transformations only and displays actual derived text/image or validation failure; it never writes files, changes the clipboard, opens apps or runs scripts. Actual Run workflow shows the steps that will have effects and requires explicit invocation. Effects execute sequentially, stop on first failure, and report completed effects (no claim of rolling back a launched app or clipboard write). Save uses security-scoped folder bookmarks and collision-safe filenames; stale bookmarks prompt for a new folder. Cancellation stops before the next step; earlier effects remain visible.

## Components and integration

New focused components under `macshot/QuickShot/`: ClipboardItem/ContentClassifier, ClipboardMonitor, ClipboardStore, ClipboardActionRegistry, ClipboardShelfView/WindowController, CopyActionPromptController, ScriptDocument/ReviewController/TerminalLauncher, WorkflowDefinition/Validator/Executor/BuilderController, and QuickShotCoordinator. Pure models and classifiers remain testable without a window server. Main-actor coordinator owns UI, source-app focus, lifecycle and subscriptions; workers own persistence/OCR/transforms. Avoid enlarging AppDelegate with feature logic.

Integration points: launch/quit, menu and shortcuts, clipboard image copy marker, committed screenshot-history updates, editor host composition, focus return. Capture generation tokens associate copies with the correct committed capture rather than an arbitrary recent screenshot. Do not repurpose the existing history models to store scripts.

## Verification and acceptance

- Unit tests: classification ambiguities, transient/concealed data, size limits, dedup/pins, corrupt/older index recovery, atomic publication failures, own-write suppression, immutable prompts, exact capture linkage, workflow type checking, real transforms, preview effect isolation, cancellation/failure reporting, shell path/argument quoting, script review invalidation.
- Native isolated UI probe with synthetic clipboard provider and generated screenshot: shelf search/pins, all workspaces, annotations/OCR, save/copy representations, script review and handoff, workflow create/reorder/preview/run, focus and prompt dismissal. No capture of private live clipboard or real script execution during tests.
- Existing macshot suite; QuickShot Release build and regression Release builds of normal/offline configurations, as required by current guidance. Verify strict concurrency and deployment compatibility.
- Runtime validation of real app, light/dark appearance and resizing, configurable shortcut, accessibility-denied fallback, screen-permission guidance and relaunch persistence.
- Acceptance means the build is runnable locally; no simulated actions masquerade as implemented features; clipboard persists/searches/pins; screenshot editing retains annotations; script save/review/Terminal handoff works; workflows persist and perform real compatible steps; errors are visible. Report any check requiring user-granted permission explicitly.

## Delivery sequence

1. QuickShot identity/configuration and clipboard storage/monitor with isolated fixtures.
2. Shelf, search/pins, copy/paste, prompt, shortcut and focus integration.
3. Screenshot editor/capture-history composition and real content actions.
4. Script editing, save and reviewed Terminal execution.
5. Workflow model, builder, preview and effect execution.
6. Native probes, regression checks and local app build.

No old app removal, account/cloud activation, migration, publishing or distribution is inferred from approval of this build.
