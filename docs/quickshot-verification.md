> Historical evidence only: this document predates the current online build and installation. Use [current regression results](quickshot-regression-results.md) and [feature parity audit](quickshot-feature-parity.md) for current status. Earlier direct-CLI live-check claims about QuickShot’s own Screen Recording/Accessibility authorization are invalid: macOS attributed those runs to Codex. They demonstrate engine behavior, not Launch Services QuickShot grants. Historical run details below are retained without reinterpreting them as current acceptance.

# QuickShot local build verification

Baseline verification on 2026-10-17. Branch: `codex/visual-shelf`.

The local Apple Silicon app is `build/QuickShot.app`. It is ad-hoc signed with the
app sandbox entitlements and uses bundle ID `com.cameroncohen.QuickShot`.
It is a local development build, not a notarized public release. No installation
replacement, migration, merge, push or publication was performed.

## Implemented

- Native persistent clipboard shelf with search, pinning, retention, copy prompts,
  pause/excluded apps, content classification, copy, save and guarded paste.
- Existing macshot screenshot editor with the shelf, capture linking, annotation,
  OCR, redaction and resize actions. Stale/corrupt editable state uses flattened pixels.
- Editable script workspace with interpreter selection, working folder, literal
  argument entry, exact review, durable files and explicit Terminal handoff.
- Saved typed workflows with presets, ordered steps, compatibility checks, pure
  previews, explicit effects, cancellation/failure reporting and terminal script review.
- Separate QuickShot build configurations, bundle identity and disabled updater;
  stock normal/offline configurations remain available.

## Verification results

| Check | Result |
| --- | --- |
| Full normal headless XCTest suite | 859 passed, zero failed/skipped |
| Full offline headless XCTest suite | 826 passed, zero failed/skipped |
| Pure core XCTest harness | 50 passed, zero failed |
| QuickShot Release build | Passed; arm64 |
| Stock normal Release build | Passed |
| Stock offline Release build | Passed |
| Ad-hoc signature, deep/strict verification | Passed on packaged app |
| Native synthetic probe | Passed |
| Whitespace/diff check | Passed |

The probe uses a separate bundle/container and generated content. It exercises
real AppKit shelf/script/workflow/editor screens in light and dark appearance at
normal and requested minimum sizes (AppKit enforces the content’s usable height),
real OCR/redaction, JSON preview and relaunch persistence. It also checks edited
text-to-script transfer, Keep editing navigation, dirty workflow drafts, selected redaction categories and
canonical identity in duplicate-copy prompt actions. Snapshots and logs are under
`build/quickshot-probe/` and `build/quickshot-verification/`.

## Final review and fixes

A fresh read-only reviewer examined the whole feature branch. All eight findings
were accepted for the single fix pass; the two initially labeled Minor were
regraded Important because they broke history actions or lost user drafts.

| Finding | Fix and evidence |
| --- | --- |
| Async capture hash could restore another revision | Recheck the exact committed output URL after suspension before synchronous sidecar restore; revision invariant and committed-revision integration regressions |
| Script workflow ignored Keep editing | Script navigation returns failure; workflow stops when declined; real native UI regression failed with old code then passed |
| Treat as script lost edited text | Transfer the live editor content; real native UI regression failed with old code then passed |
| Argument editor split literal newlines | Parse an unambiguous JSON string array, retaining empty/newline/literal values; parser regression |
| Unsupported shebang silently selected zsh | Exact supported shebang recognition; otherwise selection required; old behavior reproduced four assertion failures, fixed tests pass |
| Script review continued effects | Review must be terminal and runner reports awaiting review; old runner/validator failed regressions, fixed tests pass |
| Duplicate prompt used discarded UUID | Use committed matching item after deduplication; real prompt-action probe |
| Workflow drafts vanished | Compare typed draft with last successful save, and guard navigation/load/new; dirty-state regression and native probe |

The initial red runs for new revision/argument/draft APIs failed with missing
symbols, followed by green runs. The normal full suite passed 859/859 after the final integration and category cases.
No second reviewer was dispatched. No deferred minor findings remain. The duplicate-prompt correction has green
native integration coverage; no separate old-behavior red replay was recorded.

## Runtime checks still requiring the user's app session

Screen Recording for actual captures and Accessibility for automatic paste are
macOS grants for the real app. Actual Terminal execution, global shortcuts across
other apps, live focus races and provider uploads were not exercised. No real
script or upload was executed. The native probes used isolated pasteboards; one
earlier failed test accidentally wrote synthetic `hello` to the general clipboard
before injection was fixed, which was disclosed during the build. The previous
clipboard was not read or restored.

OCR/redaction detects known patterns, not every sensitive value. Review redacted
pixels before sharing. Keyboard responder behavior and every possible layout
were not exhaustively exercised. The app is packaged for this Apple Silicon Mac.

## Rulings made during implementation

- Ruling: Use the existing clean feature checkout rather than adding a worktree — user asked to start in the shared project; avoids another consent gate — cost: feature branch checkout is modified directly.
- Ruling: Use QS-prefixed component names — avoids collisions with upstream clipboard classes — cost: plan type names mapped consistently to prefixed names.
- Ruling: Isolated SwiftPM XCTest harness verifies pure core while Xcode package repair/build proceeds — baseline failed package resolution before tests — cost: full project suite still required before completion.
- Ruling: Every committed screenshot is inserted into shelf by its exact committed ID and payload hash — avoids guessing latest capture or a time window — cost: independently encoded copies can appear as separate image entries; editable reopening requires matching saved hash.
- Ruling: Pure core fixtures also run as a dependency-free SwiftPM harness — 40/40 passed; full Xcode suite required and run.
- Ruling: Native runtime probe uses its own bundle/container and synthetic data — keeps private clipboard/history out of UI snapshots — cost: live permission grants remain user runtime checks.
- Ruling: Keep the approved sandbox boundary; actual run opens reviewed durable script/launcher in Terminal with NSWorkspace — cost: output/exit status are shown in Terminal, not an embedded app console.
- Ruling: Add decoded image dimension/40-megapixel bounds before materializing compressed clipboard images — avoids small encoded files exhausting memory — cost: larger captures are skipped from clipboard history, while upstream captures remain in screenshot history.
- Ruling: Split dense contextual action rows into groups of four — preserves legibility at native minimum width — cost: one extra row for text actions.
- Ruling: Test consolidation uses 41 pure core cases plus native-service integration cases and existing upstream snapshot/clipboard/recovery coverage rather than duplicating equivalent tests under every planned name — cost: runtime UI and permission-dependent behaviors are checked through native probe/manual permission checks rather than headless mocks.
- Ruling: All clipboard mutations share an injected pasteboard, and copy events preserve the active editing session — avoids testing against live clipboard and protects unsaved edits — cost: arriving copies no longer force selection to latest item.
- Ruling: Focus return stays in AppDelegate, with an explicit approved paste target — preserves existing titled-window handling — cost: automatic paste can fall back to manual if cooperative activation is denied.
- Ruling: Terminal permission behavior remains a live runtime check — generated launchers and sandbox signing are verified without executing a real script — cost: OS handoff/permission denial can still require manual intervention.
- Ruling: Accessibility paste, live focus races and global shortcuts remain user permission checks — target PID/layout guards are tested without injecting keys into other apps — cost: live app/OS focus behavior remains unverified.
- Ruling: Native light/dark UI probes cover synthetic workspaces and bounded layout rather than the user’s foreground — protects private content — cost: keyboard responder behavior and every layout are not exhaustively exercised.
- Ruling: OCR/redaction synthetic fixtures establish the processing path, not universal detection accuracy — users review derived redactions before sharing — cost: novel sensitive values can remain visible.
- Ruling: Existing live uploads excluded from verification — no clipboard/workflow upload was added and no uploads authorized — cost: upstream provider credentials/network paths are not verified.
- Ruling: Script review is terminal in a workflow and reports awaiting review — prevents subsequent effects before exact script review — cost: users make later save/copy actions from the script workspace.
- Ruling: Literal arguments use a JSON array of strings — unambiguous empty/newline values without shell expansion — cost: argument entry needs JSON syntax.
- Ruling: Workflow redaction categories cover the existing five supported pattern groups, with one shared category selection per workflow — fulfills selected-category composition while retaining the approved registry — cost: separate redaction steps in one workflow share settings; arbitrary/new patterns require a later extension.

## Deferred minors

None.

## App launch

Opened `build/QuickShot.app` at the user's explicit request on 2026-10-17.
Verified the live process by the exact packaged executable path and visually
confirmed its first-use clipboard disclosure. No disclosure button was clicked. The user handles
first-use disclosure and macOS permission dialogs; no permission grants were
changed automatically. No private clipboard content was inspected during launch.

## Final integration-test correction

An extra fixture initially assumed pending history saves were publicly visible.
That assumption was wrong: the list publishes committed records only. The fixture
was corrected to assert this, then commit a new revision during the simulated hash
read and verify the old saved output is rejected. Its initial assertion failures
are not claimed as a reproduced production defect. Restoration now checks both
the committed revision and exact saved output path without another suspension.

## 2026-10-18 history shelf update

- Added a full visible-screen-width bottom shelf with 300 by 230 point cards,
  type filters, recognized-text search and explicit Open editor / Copy text actions.
- Image OCR is queued serially through on-device Apple Vision. Cancellation reaches
  the in-flight Vision request; persisted OCR sidecars count toward retention.
- QuickShot now compiles with OFFLINE, excludes the Google OAuth URL scheme,
  and is signed with sandbox entitlements containing no network or iCloud access.
  The history directory is excluded from macOS backups.
- Automatic area/full-screen capture uses clipboard/local history and suppresses
  the legacy automatic editor preference. Export and editor opening are explicit.
- Visible thumbnails use a bounded cache instead of decoding every history image.

Validation: 863 normal and 830 offline tests passed with zero failures/skips;
4 focused core tests passed, including OCR persistence, stale result rejection,
filtering, layout and cancellation before recognition. The final QuickShot Release
build, stock normal/offline Release builds, and deep/strict signature verification
passed. The isolated native probe
passed in light/dark appearance, including full-width geometry, automatic OCR,
no automatic editor, screenshot editor, scripts/workflows and persistence.
The probe uses generated fixtures and does not read the system clipboard.

Updated /Applications/QuickShot.app and build/QuickShot.app, preserving application
preferences and history. Rollback bundles: build/app-rollback/20261018-120515/.
Verified the installed app process and live categorized Clipboard History panel.
macOS showed a Screen Recording reminder after the update; actual capture and
Accessibility paste permission remain user-controlled and were not bypassed.
