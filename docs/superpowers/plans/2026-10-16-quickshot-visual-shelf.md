# QuickShot Visual Shelf Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the approved native visual shelf, clipboard content actions, screenshot workspace, reviewed script execution and custom workflows.

**Architecture:** New services and views live under `macshot/QuickShot/`, with minimal marked integration hooks in existing app/editor files. An immutable clipboard model connects serial persistence, main-actor UI, content transformations and typed workflow execution. Existing image rendering/history remains authoritative.

**Tech Stack:** Swift, AppKit, Carbon, Vision, CryptoKit, Foundation, existing macshot Xcode project and XCTest.

**Spec:** `docs/superpowers/specs/2026-10-16-quickshot-visual-shelf-design.md` (approved 2026-10-16).

## Global Constraints

- Swift and AppKit; macOS 12.3 deployment target; no webview product UI, SwiftData, or Clipbara dependency.
- QuickShot identity `com.cameroncohen.QuickShot`; automatic updates disabled until a dedicated feed exists.
- Preserve sandboxing and existing macshot normal/offline configurations.
- Clipboard limits: 500 unpinned entries, 250 MiB unpinned payloads, 1 MiB per text item, 32 MiB per encoded image.
- Monitor interval about 0.5 seconds; prompt timeout five seconds, paused during interaction; default shelf shortcut Cmd+Shift+V.
- Main-actor UI and coordinator; background persistence/OCR/transforms. Lenient decoding and atomic publication.
- Existing screenshot output keeps PNG/TIFF bytes; no sandbox-only screenshot file URL on the clipboard.
- Run is always reviewed, immutable and explicit; execution happens in Terminal with normal user account access.
- Preview never saves files, changes the clipboard, opens applications or executes scripts.
- No migration, old app removal, cloud activation, installation over another app, publishing or distribution.

## Review Focus

- Clipboard changes mid-read: discard mixed snapshots; test in Task 1.
- Dedup of a pinned item under retention pressure: preserve identity and pin; test in Task 1.
- Source app quits or focus changes before paste: copy only, never type into an unintended app; test in Task 2.
- Corrupt editable history would expose unredacted pixels: use flattened capture; test in Task 3.
- Arguments containing quotes, newlines, command substitutions or leading dashes: pass literally and invalidate review on changes; test in Task 5.

## Task 1: Durable clipboard service

**Create:** `macshot/QuickShot/ClipboardItem.swift`, `ContentClassifier.swift`, `ClipboardStore.swift`, `ClipboardMonitor.swift`.
**Test:** `macshotTests/QuickShotClipboardTests.swift`.

**Interfaces:**
- `ClipboardContent`: text with optional sanitized rich representation, encoded image data, or file reference URLs; `ClipboardKind`: text/script/json/url/image/file.
- `ClipboardItem`: UUID, content hash, kind, payload, date, source app, pin, optional committed capture ID.
- `ContentClassifier.classify(text: String) -> ClipboardKind`.
- `ClipboardStore` serial asynchronous load/insert/pin/remove/drain; completion returns committed immutable items or error.
- `ClipboardMonitor` receives injected pasteboard/source provider, emits immutable snapshots or visible skip reason; start/pause/stop.

- [ ] Write failing tests `testOrdinaryTextIsNotScript`, `testJSONAndShebangClassification`, `testMixedPasteboardGenerationIsDiscarded`, `testTransientAndConcealedItemsSkipped`, `testOwnWriteDoesNotPrompt`, `testOversizeTextAndImageSkipped`, `testDedupPreservesPinnedIdentity`, `testRetentionDoesNotRemovePins`, `testCorruptIndexDoesNotDeletePayloads`, `testFailedIndexWriteDoesNotPublishItem`, `testOldIndexDecodesWithDefaults`. Fixtures use isolated pasteboards and temporary directories.
- [ ] Run `scripts/run-tests.sh QuickShotClipboardTests`; verify failure because service is absent.
- [ ] Implement providers, SHA-256 content identity, immutable snapshots, bounded serial admission, recovery and atomic index transactions. Preferences are separate from payload storage. Pinned storage usage is queryable.
- [ ] Rerun focused tests; verify restart restores items, payloads precede index and limits match the spec.
- [ ] Commit only the service and tests.

## Task 2: Native shelf, prompts, focus and paste

**Create:** `macshot/QuickShot/ClipboardShelfView.swift`, `QuickShotWindowController.swift`, `CopyActionPromptController.swift`, `ClipboardPasteService.swift`, `QuickShotCoordinator.swift`, `QuickShotSettingsController.swift`.
**Modify:** `macshot/AppDelegate.swift`, `macshot/Services/HotkeyManager.swift`.
**Test:** `macshotTests/QuickShotInteractionTests.swift`.

**Interfaces:**
- `ClipboardShelfView.update(items: [ClipboardItem], selectedID: UUID?)`; delegates select/copy/paste/pin/search.
- `QuickShotCoordinator.start()`, `showShelf()`, `stop(completion:)`; owns subscriptions, source app and windows.
- `ClipboardPasteService.paste(item: ClipboardItem, target: TargetApplication?)`; dependencies inject pasteboard, accessibility and frontmost target checks.
- `CopyActionPromptController.show(item: ClipboardItem)` snapshots item and available actions.

- [ ] Write failing tests `testPromptKeepsOriginalItemAfterNewCopy`, `testPromptPausesDismissalDuringInteraction`, `testPasteDeniedCopiesWithoutKeystrokes`, `testTargetExitOrFocusChangePreventsPaste`, `testDismissDoesNotDeleteHistory`, `testExcludedAppNotPersisted`, `testHotkeyCollisionReported`. Simulated clock/target operations live in test utilities.
- [ ] Run `scripts/run-tests.sh QuickShotInteractionTests`; verify expected missing-feature failure.
- [ ] Implement native collection cards, search, Recent/Pinned, arrows/Return/Escape routing, menu integration and configurable hotkey slot. Extend registration to return collision status without breaking existing callers.
- [ ] Implement nonactivating prompt, settings for pause/exclusions/prompt types, first-use retention disclosure and paste permission fallback. Focus uses the existing centralized AppDelegate return path; never hide the app.
- [ ] Run focused tests and native fixture probe for shelf selection, search, pin, keyboard and prompt dismissal; verify clipboard writes do not loop.
- [ ] Commit this native interaction deliverable.

## Task 3: Screenshot workspace and capture bridge

**Create:** `macshot/QuickShot/CaptureClipboardBridge.swift`, `ScreenshotWorkspaceHost.swift`.
**Modify:** `macshot/Services/ImageEncoder.swift`, `ScreenshotHistory.swift`, `macshot/UI/Editor/DetachedEditorWindowController.swift`, `QuickShotWindowController.swift`.
**Test:** `macshotTests/QuickShotCaptureBridgeTests.swift`.

**Interfaces:**
- Bridge generates tokens for snapshot copies and attaches committed history IDs; no time-window guess of recent capture.
- `ScreenshotWorkspaceHost` composes reusable editor content and an independent shelf region; rendering remains in EditorView.
- Coordinator opens item using `ScreenshotHistory.loadEditableCapture(for:)` or flattened image fallback.

- [ ] Write failing tests `testCopyMatchesExactCommittedCapture`, `testFailedCaptureSaveHasNoHistoryLink`, `testMissingEditableSidecarUsesFlattenedImage`, `testImageClipboardContainsPNGAndTIFFNotFileURL`, `testOCRUsesComposedRedactedImage`, `testSaveUsesOneEditorRevision`.
- [ ] Run `scripts/run-tests.sh QuickShotCaptureBridgeTests`; verify expected failure.
- [ ] Extract editor host composition without duplicating drawing, tool handlers or save logic. Keep shelf visible under selected image/editor, preserve editor undo ownership and coordinate conversions.
- [ ] Connect capture/import, crop/annotations/redaction, OCR, save/copy and committed history changes. OCR cancels obsolete completions; no hidden raw text is returned from covered regions.
- [ ] Run focused tests and existing `UploadAndClipboardTests`; inspect light/dark editor and resizing with synthetic images.
- [ ] Commit the capture/editor integration.

## Task 4: Content actions

**Create:** `macshot/QuickShot/ClipboardActionRegistry.swift`, `ContentTransforms.swift`, `ContentActionController.swift`.
**Test:** `macshotTests/QuickShotContentActionTests.swift`.

**Interfaces:**
- `ContentTransforms.apply(_:to:)` consumes immutable content and returns transformed content or error.
- Registry returns actions compatible with kind; controller performs copy/save/open through explicit effect services.
- Reuse Vision OCR, image output and sanitizer services rather than alternate implementations.

- [ ] Write failing tests `testPlainCopyRemovesFormatting`, `testTrimAndCasePreserveOriginal`, `testJSONFormattingAndValidationErrors`, `testHTTPURLAllowedAndOtherSchemesRequireReview`, `testImageResizePreservesAspectRatio`, `testFileReferenceNotReadWithoutSelection`, `testRichHTMLUsesSanitizer`.
- [ ] Run `scripts/run-tests.sh QuickShotContentActionTests`; verify failure.
- [ ] Implement text edit/trim/case/line endings, JSON parse/format/save, URL copy/open/save, image OCR/redact/resize/save/edit, file-reference reveal and explicit open. Derived content keeps original evidence.
- [ ] Run focused tests; verify canceling save leaves files and clipboard untouched and failed operations show errors.
- [ ] Commit the content-action deliverable.

## Task 5: Script document and reviewed Terminal handoff

**Create:** `macshot/QuickShot/ScriptDocument.swift`, `ScriptWorkspaceController.swift`, `ScriptReviewController.swift`, `TerminalLauncher.swift`.
**Test:** `macshotTests/QuickShotScriptTests.swift`.

**Interfaces:**
- `ScriptDocument` owns original and edited text plus interpreter, literal argument array and chosen directory.
- `ScriptExecutionSnapshot` is immutable; review authorization refers to exactly its revision/digest.
- `TerminalLauncher.makeLauncher(snapshot:scriptURL:) -> String`; `launch` uses NSWorkspace after user-selected atomic durable export.

- [ ] Write failing tests `testAllExecutionInputChangesInvalidateReview`, `testRestoreOriginalInvalidatesReview`, `testUnknownInterpreterNeedsSelection`, `testArgumentsAreLiteralIncludingDollarBackticksQuotesAndNewlines`, `testRunDialogCancellationDoesNotExportOrLaunch`, `testLauncherSetsWorkingFolderAndReportsExitCode`, `testEveryRunNeedsFreshReview`.
- [ ] Run `scripts/run-tests.sh QuickShotScriptTests`; verify failure.
- [ ] Implement ScopedUndoTextView editing, Copy/Save/Pin/Restore, interpreter selection, one-argument-per-row editor, working-folder picker and exact review confirmation.
- [ ] Generate quoted launcher and durable reviewed script in chosen folder; chmod launcher executable and open using Terminal via NSWorkspace. Explicitly show execution outside QuickShot's sandbox. Report handoff only, never inferred completion. No automation entitlement or subprocess execution.
- [ ] Run focused tests and fake-workspace handoff probe; inspect generated launcher bytes without executing user scripts.
- [ ] Commit script actions and handoff.

## Task 6: Typed custom workflows

**Create:** `macshot/QuickShot/WorkflowDefinition.swift`, `WorkflowStore.swift`, `WorkflowValidator.swift`, `WorkflowExecutor.swift`, `WorkflowBuilderController.swift`.
**Test:** `macshotTests/QuickShotWorkflowTests.swift`.

**Interfaces:**
- Definition: UUID/name/accepted kind/placement/ordered steps with typed settings and bookmark data.
- Validator maps registry input/output types and errors on incompatible steps.
- `WorkflowExecutor.preview(definition:input:)` runs pure transformations; `run(definition:input:)` runs reviewed sequential effects with cancellation and completed-step report.
- Builder creates, edits, reorders, removes, persists and selects workflows; script step opens review rather than executing.

- [ ] Write failing tests `testIncompatibleChainsRejected`, `testPreviewCannotInvokeAnyEffect`, `testRunSnapshotsInputAndSteps`, `testFirstFailureStopsLaterEffects`, `testCancellationKeepsCompletedEffectsReport`, `testStaleFolderBookmarkRequestsAccess`, `testSaveNamesDoNotCollideOrEscapeFolder`, `testScriptStepAlwaysOpensFreshReview`, `testUnknownPersistedStepNotSilentlyExecuted`.
- [ ] Run `scripts/run-tests.sh QuickShotWorkflowTests`; verify failure.
- [ ] Implement lenient definition persistence, supported registry from Task 4, OCR/redaction/resize steps, save/copy/path/open steps, bookmarks and collision-safe atomic outputs.
- [ ] Build native workflow form with accepted kind, placement, ordered rows/settings and preview/run. Seed Share a clean capture, Keep a useful script and Clean up JSON with valid chains. Preview shows real derived image/text and effect summary.
- [ ] Run focused tests and native fixture probe to create/reorder/save/reload/preview/run workflows; verify image redaction precedes OCR when configured and side effects require actual Run.
- [ ] Commit workflows.

## Task 7: QuickShot build identity, runtime probes and delivery

**Create:** `macshot/QuickShot/QuickShot.xcconfig`, `QuickShot-Info.plist`, shared QuickShot scheme, `scripts/build-quickshot.sh`, `scripts/probe-quickshot.sh`, `docs/quickshot.md`.
**Modify:** `macshot.xcodeproj/project.pbxproj`, `macshot/Services/BuildVariant.swift`, `macshot/AppDelegate.swift` lifecycle/update setup; plan progress.
**Test:** native probe fixtures and existing project suite.

**Interfaces:** QuickShot scheme/configurations inherit macshot settings with `QUICKSHOT` compilation flag and separate identity; coordinator hooks execute only in that variant. Tests directly compile new sources via synchronized groups.

- [ ] Verify scheme identity/updater gating assertions fail before QuickShot configuration exists. Establish existing build/test baseline and report any pre-existing failures by name.
- [ ] Add QuickShot Debug/Release configurations and scheme, plist display identity, separate Application Support namespace, disabled updater initialization, existing sandbox entitlements and build script producing a local ad-hoc signed app. Do not alter stock update feeds.
- [ ] Add compile-flag-isolated probe entry point with synthetic pasteboard, screenshot, source app and effect adapters. Generate actual AppKit snapshots and check UI actions, storage relaunch, permission-denied paths and focus. Probe never monitors the live clipboard.
- [ ] Run `scripts/run-tests.sh` and `scripts/run-tests.sh --offline`; run Release `xcodebuild -scheme macshot -configuration Release build CODE_SIGNING_ALLOWED=NO` and offline equivalent; run QuickShot Release build through the build script. Retain logs and results for failures.
- [ ] Run native probe in light/dark at representative window sizes; verify Cmd+Shift+V, real annotation composition, OCR, script review, workflow effects and shutdown draining. Permission-dependent live checks are reported rather than falsely marked passed.
- [ ] Inspect `git diff --stat`, stage only intended files, commit final deliverable. Report local app path, test evidence and permission steps. No push/publication or replacement installation.

## Delivery record — 2026-10-17

Native execution implemented Tasks 1–7 on `codex/visual-shelf`. Components use
QS prefixes and some planned helper files are consolidated into the coordinator,
workflow definition/runner and native controls. Test names and commit boundaries
were consolidated; the original checklist is preserved as the planning recipe,
not a claim that every named fixture was independently implemented. The final
verification report records actual coverage, review fixes, deviations and live
permission checks: `docs/quickshot-verification.md`.

The packaged local app is `build/QuickShot.app`; it was opened at the user's
explicit request. No merge, push, publication, migration or replacement install.
