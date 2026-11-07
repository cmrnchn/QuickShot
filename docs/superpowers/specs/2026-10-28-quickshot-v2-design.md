# QuickShot v2 — audit and proposed design

Status: proposal for review; no v2 implementation, builds, installations, permission changes, or data migration performed by this audit.

## Recommendation

Build a fresh native QuickShot application shell around the proven macshot capture, annotation, and recording engines. Replace the clipboard model, selection state, action routing, and job ownership together. Another visual reskin would leave the observed source defects intact; a complete media-engine rewrite would discard the strongest part of this project.

The product should combine macshot's capture/editing depth with Paste's retrieval/reuse discipline. Content analysis supplies relevant actions. Explicit user intent authorizes effects.

## Evidence and boundaries

Audit date: October 28, 2026. Read current dirty source on `codex/visual-shelf`, HEAD `cedbcde`, and local macshot reference `upstream/main` `4c1361e` dated October 1. No Git refs were fetched or modified. Current public documentation was checked separately; the local reference is not asserted to be current upstream.

The installed QuickShot bundle reports 3.5.2, team `KZDJ5M95R5`, executable modified October 22 at 17:08:56. Installed macshot reports 4.4.0-beta.6. Version labels alone do not establish which code/features are present. The October 22 checkpoint says the latest OCR/scroll/script fixes were never built and installed. Current source still contains those uncommitted changes.

Findings below are source-confirmed control/data-flow problems, not new reproductions against installed apps. Prior test results are historical: the last full run reported 886/890 passing, later targeted fixes passed, and the subsequent rerun was interrupted. The GIF cadence mismatch remains unresolved. This audit does not certify uninstall readiness.

## Findings that change the design

| Priority | Finding and concrete trigger | Consequence | Source evidence |
|---|---|---|---|
| P1 | Select A, request Paste, copy B during the 150 ms delay. The callback checks focus but not clipboard generation or paste request identity. | The posted shortcut can paste B. Repeated requests can post multiple shortcuts. | `macshot/QuickShot/QuickShotCoordinator.swift:117-136` |
| P1 | Copy ordinary text in an excluded app, switch apps before the 500 ms poll. | Attribution/exclusion uses the app active at poll time, not a verified producer. Sensitive markers help but cannot make app-based exclusions exact. | `ClipboardMonitor.swift:19-44` |
| P1 | Load a workflow file containing a supported definition and one with an unknown operation, then save another definition. | Lenient decoding can drop the unknown definition and the next save overwrites only survivors, despite preservation wording. | `WorkflowStore.swift:6-24`; `Model/LenientDecoding.swift:42-47` |
| P2 | Select A, filter it out or search to no matches, then choose Paste/Copy/Delete. | Actions still address the global selection, including an invisible item. | `ClipboardShelfView.swift:55-95,124-130` |
| P2 | A selected unpinned item is evicted while new history arrives. | The old item value remains selected; later actions can target an absent record. | `QuickShotCoordinator.swift:59-63` |
| P2 | Save/update a screenshot while clipboard monitoring is paused. | The screenshot bridge still imports a second clipboard record. Capture history and clipboard collection have separate admission/retention semantics and duplicate blobs. This is an unresolved policy boundary, not automatically a broken pause switch. | `Services/ScreenshotHistory.swift:143-151`; `QuickShotCoordinator.swift:174-181` |
| P2 | Copy content with multiple pasteboard items, HTML and text alternatives, or file/image alternatives. | The monitor chooses one branch and the model loses representations/order; replay is a reconstructed subset. | `ClipboardMonitor.swift:31-44`; `ClipboardItem.swift:4-28`; `QuickShotCoordinator.swift:117-123` |
| P2 | A file reference survives restart, move, or deletion. | Plain URLs do not establish durable access or preserve file bytes; metadata also contributes zero to the current byte budget. | `ClipboardItem.swift:17,28,44-46`; `ClipboardStore.swift:13-46` |
| P2 | Quit while a record write finishes after OCR cancellation. | The write completion can schedule new OCR during drain. Jobs lack a shared stopping phase. | `QuickShotCoordinator.swift:53,59-64,95-111` |
| P2 | Start a workflow, encounter its modal confirmation, trigger another start in the nested event loop. | The first run has not reserved its slot; overlapping run admission is possible. | `QuickShotCoordinator.swift:222-227` |
| P2 | Image → Save → OCR → Open. | The validated sequence opens the saved image rather than the newer text result; current output and saved artifact are conflated. | `WorkflowDefinition.swift:36-48`; `QuickShotCoordinator.swift:230-245` |
| P2 | Change a workflow's input/categories/dimensions while preview is running. | Successful and failed completions are not consistently bound to the complete input/definition revision; stale errors can open dialogs. | `WorkflowBuilderController.swift:135-172` |
| P2 | Passive clipboard admission fails while workspace is closed. | `report()` can open a modal alert, violating quiet copying. | `QuickShotCoordinator.swift:35-36,55,115` |
| P2 | Navigate many cards using arrows. | Selected cards are not scrolled into view; every refresh rebuilds all cards. Store load eagerly reads all retained payloads; pins escape the ordinary budgets. | `ClipboardShelfView.swift:59-68,124-130`; `ClipboardStore.swift:13-46,58-63` |
| Product gap | Enable “Show in copy prompt.” | The exposed workflow option has no live prompt call site. Keep quiet copy; remove the misleading option. | `WorkflowBuilderController.swift:10`; `CopyActionPromptController.swift`; no construction call sites found |
| Product gap | Ask the screenshot editor to become a QuickShot workspace. | The wrapper currently applies a theme/minimum height; it does not integrate the two libraries or action systems. | `ScreenshotWorkspaceHost.swift:5-10`; `DetachedEditorWindowController.swift:213-218` |

Additional constraints: single mutable status callbacks cannot reliably feed several surfaces; pinned data needs an explicit disk budget; recopying currently overwrites source metadata; stale selection and user drafts must be separate concepts.

## Where macshot and Paste differ

| Area | Reference behavior | Current QuickShot difference | v2 contract |
|---|---|---|---|
| Capture | macshot's standard flow leaves a selected area available to annotate, then copy/save. | QUICKSHOT forces quick output for area/fullscreen and ignores the inherited open-editor preference. | Distinct Quick Capture and Capture & Annotate commands; no hidden preference that is ignored. Preserve fast capture as a deliberate route, not a global mode flag. |
| Media editing | macshot provides image annotation, editable capture history, recording/Studio, OCR/QR/translation, scroll and exports. | Much is inherited; clipboard workspace and media windows remain separate products. | Keep engines and editable projects; one logical catalog and consistent shell, with specialized editors. |
| Capture history | macshot's editable originals/revisions are primary capture records. | A bridge copies committed PNGs into another store and reads them back to regain editability. | One asset identity; original, rendered revision, OCR and sections are related artifacts, not unrelated copies. |
| Recall/paste | Paste documents keyboard search, visual history, plain-text paste and source/type/date filters. | Basic type/string filtering, one global selection and a delayed shortcut. | Visible-result selection, clear paste modes, a cancellable paste transaction and richer retrieval. |
| Organization | Paste documents named pinboards and ordered Paste Stack. | Boolean pins; no equivalent ordered stack or board model. | Collections and a user-started sequential paste queue after single-item paste is reliable. |
| Rich content | Paste emphasizes reusing copied text, images, links and files. | Single-kind items and limited representation capture. | Publish a tested representation contract; preserve supported alternatives and multi-item order. Do not promise arbitrary app-private format fidelity. |
| Synchronization/AI | Paste documents cross-device features and newer optional intelligent tools. | Local-only implementation, no equivalent product. | Local-first desktop v2. Sync, predictive AI and MCP are parked; none is required to repair local behavior. |
| Horizontal scroll | Current macshot documentation advertises both axes. | Inspected local controller registers vertical shifts. Section tiling is not horizontal acquisition. | Freeze the replacement reference version; implement/test horizontal acquisition before claiming its parity, or explicitly retain this gap. |

References checked October 28: [macshot repository](https://github.com/sw33tlie/macshot), [Paste on Mac](https://pasteapp.io/help/paste-on-mac), [Paste search](https://pasteapp.io/help/search-and-filters), [Pinboards](https://pasteapp.io/help/organize-with-pinboards), [Paste Stack](https://pasteapp.io/help/using-paste-stack). These are documented reference behaviors, not hands-on certification of either installed reference app.

## Accepted constraints and proposed defaults

Accepted: copying stays quiet; ⌘⇧V opens the shelf; compact translucent/glass surfaces; editors open explicitly; Option+T is text capture; scrolling exports must be readable; local data/originals stay recoverable; no cloud-upload setup is required. The user reaffirmed quiet copying in this planning turn.

Proposed technical choices: Swift/AppKit; minimum macOS 12.3; newer capture/vision/material APIs availability-gated; system SQLite3 for the v2 metadata/FTS catalog and immutable file-backed media; UserDefaults for preferences. No Electron, new cloud service, or speculative media-engine rewrite. These are recommendations, not newly approved implementation decisions.

Proposed initial limits: one background analysis worker, 32 MiB thumbnail cache, paged catalog reads; no eager full-history image decode. Preserve existing history's 500-item/250 MiB rolling defaults during import unless the user changes them. Pinned assets count toward disk reporting and a separately visible budget; they are never silently evicted. If that budget is full, explain and reject a new pin or request space—do not silently discard existing pins.

## Decisions settled for this proposal

These are recommended defaults for review, not claims of new user approval.

1. **Replacement reference:** installed macshot 4.4.0-beta.6, frozen by bundle hash and a feature/action inventory before execution. Current public documentation is supplementary. Both vertical and horizontal scroll capture are v2 requirements; horizontal acquisition must pass its own test, not be inferred from rectangular export tiles. Paste is a behavior reference for local retrieval, collections, plain-text paste and ordered reuse; full Paste commercial-feature parity is not promised.
2. **Capture routes:** Quick Capture selects then copies an image and keeps a recoverable capture document; Capture & Annotate selects then stays in the annotation flow. Map current user shortcuts deliberately at migration; do not silently repurpose them. “Include my captures in Clipboard History” controls membership in that view only. Capture documents remain in Captures either way; “Pause clipboard collection” pauses observation of other apps, not explicit capture commands.
3. **Retention:** the 500-item/250 MiB rolling budget applies only to observed clipboard-history memberships. Removing that membership cannot delete an asset referenced by a collection, capture document, recording project or open job/document. New capture/recording originals require explicit deletion; v2 does not turn rolling clipboard limits into original-media cleanup. Existing capture-retention preferences are imported visibly but destructive automatic cleanup stays disabled until explicitly configured. Collections default to a separate 250 MiB new-pin budget; over-budget imports stay intact and block further pinning until resolved. Disk usage is shown separately for rolling history, pinned assets and original media.
4. **Scripts:** exact reviewed source/interpreter/arguments/folder are handed to Terminal through the existing user-selected launcher model. Production status says “Handed to Terminal”, not “Script completed”. A test fixture's generated marker proves actual execution; arbitrary production scripts do not gain an unverifiable completion claim. Cancel before dispatch prevents launch; after handoff the user controls execution in Terminal. No background script automation.
5. **Sequential paste:** user selects ordered saved items and starts a queue explicitly. A configurable Paste Next shortcut (unassigned until chosen and successfully registered), or the visible Paste Next command, sends one item per invocation. Standard ⌘V remains standard clipboard paste. Each invocation binds the currently intended external destination; unexpected focus/clipboard changes during its transaction abort without advancing. Advance after guarded key dispatch, label that outcome “sent”, and offer Previous/retry because arbitrary apps do not acknowledge consumption. New copies never silently join or reorder an active queue.
6. **Legacy host boundary:** a fresh root controller uses explicit capture/editor adapters. Inventory existing `NSApp.delegate as? AppDelegate` consumers and move only their required focus/output/export/settings access behind an application-services protocol. Do not assume the current editors work under a new delegate unchanged. Geometry, renderers, undo and media originals remain owned by their existing engines.

## Content-driven handling: exact placement

```mermaid
flowchart TD
  A[Clipboard observer or explicit capture] --> B[Snapshot and admission policy]
  B --> C[One content catalog: asset and revision]
  C --> D[Local analysis: OCR and semantic traits]
  D --> E[Contextual actions in shelf or workspace]
  U[Explicit user intent] --> F[Action admission and immutable request]
  E --> F
  F --> G[Owned job: transform, copy, paste, save or review]
  G --> H[Result artifact and job outcome]
  H --> C
```

Use typed coordinator methods/state transitions, not a general-purpose event bus. The same path accepts a capture result and an observed copy; neither UI callbacks nor a history-save hook may secretly create a second ingestion path.

- **Asset / revision:** immutable identity and payload references. Text, image, files, and video are payload families; a recording project owns its original and sidecars.
- **Representations:** ordered pasteboard items with bounded, allowlisted representations. Plain text, RTF, safely sanitized HTML, PNG/TIFF and file references have separate tested contracts. Do not read or replay arbitrary private representations by default.
- **Traits:** JSON, HTTP link, probable code/script, OCR text, QR payloads, long capture. Traits can coexist; they rank compatible actions and never grant permission.
- **Source evidence:** explicit capture origin is known; clipboard producer can be unknown. Record observed app and confidence separately. Never present the 500 ms foreground-app heuristic as authoritative provenance.
- **Events:** content received, admission rejected, asset committed, analysis finished/failed, selection changed, action requested, job outcome, lifecycle stopping. Each carries event ID, asset/revision, origin, correlation/job ID as applicable.
- **Action request:** exact input revision, action/definition revision, parameters, originating surface, and user intent. One action admission layer checks compatibility and authority before reserving a job.
- **Jobs:** queued → running → awaiting review / succeeded / failed / cancelled. Reserve before any modal or await; terminal outcomes release once. Late success AND failure from old revisions are ignored.
- **Own clipboard writes:** correlate a specific generation to a known job. Avoid permanent trust in a marker string. Explicit derived results enter the catalog through their job outcome; polling does not duplicate them.

### Event examples

| Trigger/content | Quiet background behavior | Actions when requested | Forbidden implicit effect |
|---|---|---|---|
| Copy screenshot | Store/admit once; index OCR locally if enabled. | Paste image, annotate, copy text, save, redact. | Open editor, replace clipboard with OCR, upload. |
| Option+T selection | Recognize selected pixels with cancellable progress. | Successful explicit text capture copies text only; no-result leaves clipboard unchanged and reports locally. Pixels remain transient unless explicitly saved. | Fall through to image copy; cancelled job overwrites later clipboard. |
| Copy JSON or script-like text | Retain text representation; add semantic traits. | Format/validate JSON; edit/copy; Review & Run for a script. | Execute because a classifier says script. |
| Copy HTTP link | Store link/text and local metadata. | Paste/open; optional explicitly enabled preview later. | Fetch the URL or open browser automatically. |
| Finish scroll capture | Commit full original once; generate section plan. | Inspect full/sections, copy selected section, Save all. | Replace clipboard with an enormous image or silently discard missing strips. |
| Choose paste from shelf | Capture visible selected asset, destination and paste mode. | Reserve one transaction; publish chosen reps; verify focus + request + clipboard generation before sending keys. | Paste hidden selection, send two requests, paste newer unrelated clipboard content. |

Clipboard observation cannot guarantee recovery of every intermediate copy or exact producer attribution through polling. Track activation changes; treat a source transition involving an excluded app conservatively as ambiguous and skip collection. Test this policy and explain its limits. Do not claim perfect exclusion or install broad input interception to disguise the limitation.

## Screen and interaction map

| Surface | Layout and responsibility |
|---|---|
| Shelf | Compact floating glass panel on invoking display. Search/collection row, virtualized cards, one contextual primary action. Max 1000×244 pt within visible frame. Escape dismisses; arrows keep selection visible; Return pastes only a visible selection. Empty results disable actions. No automatic appearance after copy. |
| Library | Resizable metadata-first collection view; full-height navigation for History, Captures, Collections and Recordings. Source/type/date filters; stable card identities; details only on demand. |
| Image editor | One capture document with native canvas/tools; preserve annotation undo and editable originals. Inspector collapses in narrow layouts; no duplicated clipboard bar inside canvas. |
| Text/JSON | One document editor with Copy current, Save, and relevant formatting. Explicit original-versus-current revision; one clear current-output action. |
| Script review | Text editor plus interpreter/arguments/folder and exact reviewed snapshot. Every execution needs review; no automatic code runner. Failed handoff must not be described as completed execution. |
| Scroll result | A workspace mode of the same capture document: full image, readable sections, optional local transcript. Default sections ≤2000 px/edge, ≥100 px overlap, native pixels and ordered manifest; original always available. No extra unrelated history record per section. |
| Studio | Preserve recording/timeline/render/export pipeline and durable originals. Reuse shell tokens, do not force video editing into a clipboard card. |
| Workflows | Contextual compatible steps, live type transitions, revision-bound previews and explicit effects. Show output artifact identity. No dead “copy prompt” option. |
| Settings/permissions | One settings navigation. Separate Observe clipboard, Include my captures, Analyze images locally, exclusions, retention and shortcuts. Clipboard-only use needs no Screen Recording prompt. Permissions requested only by a relevant explicit action. |

Quarter-screen target: library/workspace usable at 420×560 pt with collapsed navigation/inspector; half-screen at 720×700; large at 1100×760. These are layout acceptance sizes, not mandatory default window sizes. Glass uses native material, restrained borders and tight spacing; Reduce Transparency/high-contrast appearance remain legible. Preserve accepted Linen/ink direction without opacity overlays that defeat material.

Paste defaults to the selected saved representation; Plain text is an explicit alternative. A destination-specific compatibility override is user-selected, not guessed from window contents. File references are not file backups: report missing/stale access and never remove originals. Clipboard restoration after an auto-paste cannot safely assume every app consumed data; default keeps the intentionally selected item on the clipboard. Any temporary-paste mode needs a bounded recipient/consumption contract and own-generation restoration guard.

## Reuse, replace, defer

**Reuse through adapters:** ScreenCaptureManager, overlay selection/coordinate conversion, annotation/undo/rendering, editable sidecars, OCR/QR engines and request cancellation safeguards, scroll registration/merge and lazy section cropping, RecordingEngine, Studio composition/export, stable signing/permission distinctions. Preserve native offline/update variant separation where applicable.

**Replace:** QSKind as the sole semantic truth; two independent library ownership paths; monolithic QSCoordinator callbacks; shelf global selection; paste delay without transaction; workflow persistence/preview/run admission; eager payload loading; duplicated settings/surfaces.

**Defer:** cross-device sync, cloud-first storage, automatic uploads, predictive AI selection, MCP access, a plugin marketplace, and generic user-authored event automation. User-created local workflows remain explicit. Existing cloud adapters may be preserved behind opt-in controls but are excluded from this user's replacement gate.

## Delivery and definition of ready

Ship vertical slices: (1) faithful copy → find → safe paste; (2) capture/OCR → same catalog; (3) scrolling sections; (4) editing/Studio continuity; (5) collections/stack and workflows; (6) migration/release acceptance. Each slice has a usable path and failure tests, not a separate unintegrated mini-app.

Use an isolated Preview target/container for v2 acceptance; do not replace production or reset its data while exploring. Preview has its own permissions; never treat that as lost production grants. Final production release retains stable signing identity and designated requirement. Build provenance must identify exact source tree and artifact; source tests do not certify an older installed bundle.

Migration is idempotent and reversible: preserve legacy stores and macshot originals; import references/metadata into a separate v2 catalog; reconcile capture IDs and hashes; preserve unsupported workflow raw data; produce counts/hashes and exclusions. Do not delete/GC original media or import credentials automatically. Existing private archive stays untouched.

Release gate: exact installed signed build; zero unresolved release-blocking failures; native clipboard roundtrips to TextEdit, a browser editable field, and a representative rich destination; rapid-copy/paste race; search-to-empty; file restart/access loss; Option+T text-only output/cancel/repeat; vertical and reference-required horizontal scroll integrity; section pixel coverage/export; mixed-scale displays and Spaces; image undo/save/reopen; recording/audio/pause/export/project reopen; script handoff with actual generated completion marker. Revoke/restore permissions once to test honest fallback, not repeatedly as a workaround. Human-visible evidence must accompany claims of physical hotkeys or Spaces behavior.

The existing GIF failure must be diagnosed before certifying media parity; a passing broad count cannot hide it. Work remaining outside the verified scope is listed as a limitation, never renamed “passed.”
