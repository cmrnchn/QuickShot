# QuickShot v2 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox syntax for tracking.

**Status:** proposed plan, not authorized implementation. Existing product edits remain untouched by this planning work.

**Goal:** deliver a coherent native capture-and-clipboard app whose content drives available actions and whose user intent controls effects.

**Architecture:** a metadata-first content catalog, typed application coordinator, action registry and owned jobs connect clipboard observation and explicit capture adapters. A fresh AppKit shell reuses macshot's media engines through application-services interfaces. An isolated Preview target protects existing installs and stores until migration/release acceptance.

**Tech Stack:** Swift 5, AppKit, system SQLite3/FTS, file-backed immutable media, Vision, ScreenCaptureKit and AVFoundation; UserDefaults for preferences.

**Spec:** [Audit and proposed design](../specs/2026-10-28-quickshot-v2-design.md).

## Global Constraints

- Minimum macOS 12.3; newer capture/vision/material APIs availability-gated. No Electron or new cloud dependency.
- Routine copying stays quiet; ⌘⇧V explicitly opens the shelf; Option+T is text capture; editors open explicitly.
- Separate Quick Capture from Capture & Annotate. Preserve shortcut choices through an explicit mapping.
- One asset identity can appear in History, Captures and collections. Capture/project originals are protected from rolling clipboard retention.
- 500 items/250 MiB rolling clipboard defaults; separate 250 MiB new-pin budget; existing over-budget pinned imports remain intact.
- One background analysis worker; 32 MiB thumbnail cache; paged metadata, lazy payload decode.
- No execution, network fetch/upload, file opening or clipboard replacement from semantic classification alone.
- No blanket collection of unknown/private pasteboard types; file references are not file backups.
- Preserve legacy data, supported editable projects, stable production signing and variant-specific update/offline boundaries.
- Use one compiler at a time on the reference 8 GiB Mac; no permission/hardware acceptance via direct CLI app launches.

## Review Focus

- New clipboard content arrives during focus handoff: no shortcut may paste it accidentally (Task 3).
- Foreground app changes around an excluded-app copy: conservative source ambiguity policy, with no promise of perfect attribution (Task 2).
- History filters/retention remove a selected item while a draft remains open: actions resolve visible selection, drafts keep independent revision ownership (Task 4).
- Unknown workflows or partial catalog migration: preserve original bytes and never rewrite only salvaged survivors (Tasks 6 and 7).
- Shutdown or a newer request races asynchronous OCR/preview/export: no stale result, new background work, or original loss (Tasks 1, 5 and 6).

## File and dependency map

Create v2 code under `macshot/QuickShotV2/`, leaving legacy QuickShot usable for rollback. Names below are proposed interfaces, not existing files.

| Unit | Files | Responsibility |
|---|---|---|
| Domain/runtime | `Domain/ContentAsset.swift`, `ContentEvent.swift`, `ActionRequest.swift`, `Runtime/ContentCoordinator.swift`, `JobRegistry.swift` | IDs/revisions, intent, typed transitions, stopping/drain ownership |
| Storage/observation | `Storage/ContentRepository.swift`, `SQLiteContentRepository.swift`, `BlobStore.swift`, `Ingress/ClipboardObserver.swift`, `ClipboardSnapshot.swift`, `AdmissionPolicy.swift` | transactional metadata, immutable blobs, representations/source evidence |
| Actions/paste | `Actions/ActionRegistry.swift`, `PasteTransaction.swift`, `PasteQueue.swift`, `ClipboardPublisher.swift` | shared capability contracts, guarded publication and dispatch |
| Surfaces | `UI/ShelfController.swift`, `ShelfSelection.swift`, `LibraryController.swift`, `ContentWorkspaceController.swift` | explicit invocation, virtualized views, independent draft state |
| Capture/media adapters | `Adapters/ApplicationServices.swift`, `LegacyCaptureAdapter.swift`, `LegacyEditorAdapter.swift`, `ScrollDocumentAdapter.swift`, `RecordingAdapter.swift` | reuse selection, renderers, documents and projects without hidden history imports |
| Workflows | `Workflows/WorkflowDefinition.swift`, `WorkflowRepository.swift`, `WorkflowPreview.swift`, `WorkflowRunner.swift` | strict versioned persistence, typed artifact transitions, explicit effects |
| Release/migration | `Migration/LegacyImporter.swift`, `MigrationReport.swift`, `Runtime/BuildProvenance.swift` | reversible import and exact installed-artifact evidence |

Add corresponding tests in `macshotTests/QuickShotV2/`. Configure a `QuickShotPreview` scheme/target, ID `com.cameroncohen.QuickShot.preview`, without moving or resetting the production container. Full extraction of macshot into independent packages is deferred; adapters must first prove they remove the current global-delegate coupling safely.

## Task 1: Runtime and durable content ownership

**Files:** Domain/runtime/storage units above; `Configuration/QuickShotPreview-Info.plist`, `QuickShotPreview.entitlements`; `macshot/main.swift`, project target settings; tests `ContentRepositoryTests.swift`, `JobRegistryTests.swift`.

**Interfaces:** `AssetID`/`RevisionID` wrap UUID; `ContentRef` contains both. `ContentRepository.commit(_ draft: AssetDraft, eventID: UUID) async throws -> ContentRef`; `query(_ query: ContentQuery) async throws -> ContentPage`; `payload(_ ref: ContentRef) async throws -> PayloadLease`. `ContentCoordinator.receive(_ event: ContentEvent) async`; `JobRegistry.reserve(_ request: ActionRequest) throws -> JobID`; `stopAndDrain() async`. Payload leases protect immutable blobs through active work.

- [ ] Freeze a recoverable working-tree snapshot including relevant untracked product sources; record baseline source, installed bundle hash and existing failure ledger. Do not commit unrelated dirty work or import private media into fixtures.
- [ ] Write `testDuplicateEventCommitsOneAsset`, `testFailedCommitKeepsPriorRevision`, `testHistoryEvictionPreservesCaptureAndCollectionReferences`, `testUnpinReappliesRollingBudgetWithoutDeletingProtectedOriginal`, `testCollectionMembershipAndOrderSurviveRestart`, `testDrainRefusesNewJobs`, and `testLateWriteCannotRestartOCRDuringDrain` before runtime implementation.
- [ ] Verify tests fail for the missing v2 behavior; implement the catalog/blob transaction and explicit running/stopping/stopped runtime phases. A failed commit publishes no row and removes no prior source.
- [ ] Read/write only the Preview container in this slice. Confirm metadata query does not load full image bytes. Validate orphan cleanup uses committed references and never operates on legacy originals.
- [ ] Run `scripts/run-tests.sh --quickshot ContentRepositoryTests JobRegistryTests`; review and commit only this slice's files once green.

**Deliverable:** an idempotent, bounded repository and job owner that can survive failure/quit independently of UI.

## Task 2: Clipboard fidelity, admission and contextual capabilities

**Files:** ingress units, `Actions/ActionRegistry.swift`; tests `ClipboardSnapshotTests.swift`, `AdmissionPolicyTests.swift`, `ActionRegistryTests.swift`.

**Interfaces:** `ClipboardSnapshot` contains generation, ordered items/representations, source evidence and sensitive markers. `AdmissionPolicy.decide(snapshot:activationHistory:) -> AdmissionDecision`. `ActionRegistry.available(for:analysis:context:) -> [ActionDescriptor]`; descriptors declare accepted payloads, result shape and effect/review requirements. Analysis carries `ContentRef` and analysis version.

- [ ] Test mixed text/RTF/HTML alternatives, several file items, PNG/TIFF alternatives, unsupported formats, concealed/transient markers, stale change count, admission limits and ambiguous excluded-app transitions.
- [ ] Test that JSON/link/script traits coexist with text; classification exposes actions but never authorizes effects. An image with OCR remains an image with a derived text artifact.
- [ ] Implement bounded snapshot capture and off-main persistence/analysis. Apply admission policy to both observed content and explicit capture events, with distinct retention/view membership rules.
- [ ] Correlate own clipboard generations to jobs; test one capture commit plus its clipboard write creates one logical asset, not duplicate ingestion. Passive failure becomes stored nonmodal status, never a copy-triggered alert.
- [ ] Verify `scripts/run-tests.sh --quickshot ClipboardSnapshotTests AdmissionPolicyTests ActionRegistryTests`; review supported representation limits and commit the slice.

**Deliverable:** faithful supported capture of content, explicit source uncertainty and one capability model used by all surfaces.

## Task 3: Safe paste transaction and ordered reuse

**Files:** paste action units; `Tests/PasteTransactionTests.swift`, `PasteQueueTests.swift`; adapt the existing generated paste-destination helper, preserving its private-board safety protocol.

**Interfaces:** `PasteIntent` contains exact `ContentRef`, mode and destination snapshot. `PasteTransaction.start(_ intent: PasteIntent) async -> PasteOutcome`, with outcomes `sent`, `copiedForManualPaste`, `superseded`, `clipboardChanged`, `destinationChanged`, `failed`. Inject focus controller, clock, clipboard publisher and key dispatcher for deterministic race tests. `PasteQueue.next(destination:)` reserves one cursor position; cursor advances only on guarded dispatch.

- [ ] First reproduce A → delay → clipboard B and assert zero key dispatches; reproduce two rapid requests and assert only the latest admissible request dispatches once.
- [ ] Test lost Accessibility, target termination, same app/different window focus, non-Latin keyboard layout, cancel/quit and failure to publish the chosen representations. Check clipboard generation and request identity immediately before dispatch.
- [ ] Implement Standard and Plain Text modes. Keep selected content on the clipboard by default; do not restore early based on a timer and assume consumption.
- [ ] Add explicitly started queue tests: fixed order, new copies do not join, abort does not advance, destination may be deliberately rebound at next invocation, Previous/retry works. Leave ordinary ⌘V untouched; Paste Next has no default global binding.
- [ ] Run the named unit suites, then Launch Services acceptance with generated text/image/rich/file fixtures. Record “sent” separately from verified recipient content. Review and commit the slice.

**Deliverable:** safe single-item paste first; ordered queue uses the same transaction rather than another event injector.

## Task 4: Shelf, library and focused editing surfaces

**Files:** UI units, `DraftSession.swift`; tests `ShelfSelectionTests.swift`, `DraftSessionTests.swift`, `CollectionInteractionTests.swift`, `WorkspaceLayoutTests.swift`. Use NSCollectionView or an equivalently virtualized native view, not an NSStackView containing every stored item.

**Interfaces:** `ShelfSelection.reconcile(visibleIDs:preferredID:)`; `selectedVisibleID: AssetID?` plus ordered unique `selectedVisibleIDs: [AssetID]` for explicit multi-selection; `DraftSession(base: ContentRef)` owns unsaved revision separately from history selection. Every surface resolves action targets through its local visible state and creates immutable requests.

- [ ] Test filter-to-empty clears action target; filter/delete/retention selects the first remaining visible item deterministically. First arrow after no selection selects the first visible item. Arrow navigation emits a scroll-into-view target.
- [ ] Implement shelf ≤1000×244 pt with search/collections/cards/context action; typing/search focus and Escape/Return behavior must be keyboard-tested. New background content never opens the shelf or replaces an explicit active draft.
- [ ] Test named collection create/rename/reorder/membership persistence; visible multi-selection preserves queue/drag order, and filtering cannot leave hidden action targets. Implement explicit drag-and-drop using the supported representation contract; image copy must not silently add a sandbox file URL.
- [ ] Build Library and text/JSON workspace against metadata queries and shared actions. Distinguish Copy current from Copy original and keep successful Save tied to the saved revision.
- [ ] Verify 420×560, 720×700 and 1100×760 layouts, both appearances, Reduce Transparency and keyboard focus. Inspect actual screenshots and accessibility labels before adopting the shell.
- [ ] Run named suites and a generated 10,000-record paging/scroll fixture. Record warm shelf/search latency and cache/working-set measurements on the 8 GiB reference Mac; do not fabricate performance from geometry tests. Review and commit.

**Deliverable:** one calm retrieval surface and coherent document workspace with no invisible selection or eager history decoding.

## Task 5: Capture, OCR, scroll and Studio adapters

**Files:** adapter units; modify application-services consumers in `UI/Editor/DetachedEditorWindowController.swift`, `VideoEditorWindowController.swift`, `VideoEditorWindowController+Export.swift`, `UI/Windows/{AudioMergeController,HistoryOverlayController,MediaExportProgressController,OCRResultController,SettingsWindowController}.swift`; capture orchestration bridge in `AppDelegate.swift`. Tests `CaptureRouteTests.swift`, `ScrollDocumentTests.swift`, `MediaAdapterTests.swift`.

**Interfaces:** `CaptureIntent` distinguishes quick image, annotate, text, scroll and recording. Adapters emit `AssetDraft`/`ContentEvent` exactly once; engines do not insert an additional clipboard-history record. `ApplicationServices` provides focus return, action submission, permission state, export draining and settings presentation required by inherited windows. Scroll document owns original ref plus derived region manifest.

- [ ] Inventory and freeze macshot 4.4.0-beta.6 action coverage, including image tools, editable reopen, capture modes and recording destinations. Map each to a native path and receipt, not just a toolbar button/render test.
- [ ] Test Quick Capture versus Capture & Annotate; “Include my captures” affects History membership only; paused observation does not block explicit capture. Remove the hidden post-save ingestion hook for v2 without breaking legacy behavior.
- [ ] Test Option+T drag/anchored/fullscreen/repeat, Return during recognition, no text, Escape and stale result after another capture. Successful text capture publishes only text; clipboard-only launch makes no Screen Recording request.
- [ ] Keep vertical join tests, add horizontal acquisition with asymmetric generated rows/columns, frozen headers/sidebars, short final movement, failed registration, reversals and missing overlap. Preserve uncertainty/retry state instead of silently skipping unknown content.
- [ ] Test section coverage at native pixels: ≤2000 px/edge, ≥100 px overlap, order, TIFF/PNG copying, export manifest and full original. Include readable text across boundaries; close/quit during failed history save or export cannot silently discard the only original.
- [ ] Exercise inherited image/Studio documents via the application-services adapter: undo/save/reopen, original retention, screen/audio/camera recording, pause/resume, MP4/GIF and project reopening. Diagnose the existing fractional GIF mismatch; keep its assertion.
- [ ] Run the relevant full headless suites and exact signed Preview native diagnostics on mixed-scale displays and Spaces. Review engine diffs separately from UI adapters; commit only verified adapter changes.

**Deliverable:** capture and editing feed the same catalog and explicit action model without replacing their rendering/recording internals.

## Task 6: Workflow contracts and exact script handoff

**Files:** workflow units, `UI/WorkflowController.swift`, `Actions/TerminalHandoff.swift`; tests `WorkflowPersistenceTests.swift`, `WorkflowContractTests.swift`, `WorkflowRevisionTests.swift`, `TerminalHandoffTests.swift`.

**Interfaces:** `WorkflowDefinition` has schema/definition revision and action descriptors; runtime `WorkflowValue` contains current `ContentRef` and optional `SavedArtifactRef` bound to the revision it saved. `WorkflowPreview.prepare(input:definitionRevision:)` returns a revision-bound preview; `TerminalHandoff.submit(_ reviewed: ReviewedScriptSnapshot)` returns a handoff receipt, not an execution-success claim.

- [ ] Test supported + unknown workflow definitions followed by editing another entry; preserve unsupported raw bytes and reject lossy rewrite. Add strict schema decoding or a quarantine representation, never salvage-and-overwrite.
- [ ] Use the shared action descriptors to power builder choices, validation, preview and execution. Test image → save → OCR → open: explicit Open saved file may open the image; Open current link cannot silently open an older artifact.
- [ ] Test parameter/input revision changes and closed/replaced surfaces invalidate both old successes and failures. Reserve jobs before confirmation; cancellation and partial completed effects have explicit outcomes.
- [ ] Replace the inactive copy-prompt setting with shelf action availability. Ordinary copying cannot start a workflow.
- [ ] Preserve Terminal review and selected-folder access through handoff; test quotes/arguments, cancellation, missing access and launch refusal. Regenerate the reviewed local fixture under the tested signing capability and verify a fresh completion marker. Do not bypass quarantine or use prohibited Terminal UI automation.
- [ ] Run named suites and generated native handoff acceptance; review the exact effect boundary and commit.

**Deliverable:** contextual workflows operate on explicit artifacts; scripts remain reviewed Terminal handoffs.

## Task 7: Reversible migration and installed-build release gate

**Files:** migration/release units; `scripts/build-quickshot-preview.sh`, `scripts/verify-quickshot-release.sh`; tests `LegacyImporterTests.swift`, `MigrationRecoveryTests.swift`; update feature matrix and user-facing release notes.

**Interfaces:** `LegacyImporter.stage(sources:destination:) async throws -> MigrationReport`; `verify(_ report:) async throws`; `publish(_ report:) async throws`. Report identities/counts/hashes, unsupported records and protected originals without copying credentials or falsely promising a complete import.

- [ ] Test duplicate capture/clipboard entries reconcile by verified capture revision/hash; image/OCR/sections remain related artifacts. Repeated migration is idempotent and never mutates original stores.
- [ ] Test partial migration, malformed/unsupported records, interrupted publication, stale bookmarks and disk exhaustion. Keep rollback usable and old data recoverable; no original-media GC.
- [ ] Run all headless tests after final changes and serial optimized Release build. Verify stable signature/designated requirement, exact source-tree/build provenance, supported OS floor and separate preview/production containers.
- [ ] Complete the spec's native release matrix on the exact artifact; inspect receiving text/image/rich/file content, not just event posting. Preserve human confirmations for hotkeys/Spaces and list any unverified feature explicitly.
- [ ] Present the concrete Preview result for review. After release authorization, install with rollback plus before/after support/preferences hashes; recheck the installed artifact. Do not uninstall macshot or delete its data as part of installation.

**Deliverable:** a traceable, reviewable replacement with a reversible cutover, not a source-only success claim.

## Completion and review order

First review the spec's default decisions: both capture routes; one catalog with separate view membership; protected media retention; explicit Terminal handoff; dedicated, user-started Paste Next; local-first scope. Validate the first end-to-end slice before spending on broad UI polish or optional integrations.

The plan is complete when the design decisions and sequence are reviewable. Product completion requires every release-gate receipt. No implementation is started merely because this document exists.
