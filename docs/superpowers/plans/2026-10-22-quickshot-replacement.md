# QuickShot Design Implementation and Replacement Verification

> For agentic workers: implement isolated UI and audit tasks, then integrate and verify together.

**Goal:** Implement the approved Figma layouts in native QuickShot and produce evidence for whether it can replace installed macshot.
**Architecture:** Retain the shared macshot capture, annotation and recording engines. Apply QuickShot-specific visual components and window composition. Keep real permissions and provider services distinct from fixture tests.
**Tech stack:** Swift, AppKit, ScreenCaptureKit, XCTest.
**Spec:** docs/design/quickshot-figma-brief.md and Figma jKUjvHTWa9t34YspJ6l6pe.

## Constraints

Preserve existing dirty work, original media and settings, stable certificate signing, local clipboard storage, explicit script review/Terminal handoff, pure workflow preview, silent copying, and manual shelf opening with Command-Shift-V. Do not uninstall macshot until replacement readiness is established. Do not send private data or execute real scripts as test fixtures.

## Tasks

- [x] Audit normal macshot versus QuickShot build/runtime features and installed metadata.
- [x] Run the complete QuickShot headless suite in isolated build output.
- [x] Implement shared Linen/ink controls, glass shelf and compact content cards.
- [x] Implement editor/workflow/script layouts without losing existing controls or draft protection.
- [x] Adapt shared screenshot/video/utility chrome within QuickShot compilation boundaries.
- [x] Build/sign the final app and run native generated-content integration probes, including light/dark and minimum sizes.
- [x] Verify installed-app owned-window capture, recording, physical shelf shortcut and guarded generated paste; broader capture/hotkey coverage remains bounded.
- [x] Record passed, failed, unavailable and untested results per feature. Resolve failures; report any blocker to safe macshot removal.
- [x] Install the signed online build with rollback backup and preserved data; readiness remains conditional on live acceptance.

## Review focus

Clipboard copying never opens UI; Escape and keyboard navigation remain reliable. Compact layout preserves all actions using secondary menus. Capture permission is only requested for capture. Editable sources survive export, reopening, failed saves and cancellation. Disabled network features are reported as parity gaps, never silently enabled or reported as tested. Actual permission/device/provider tests are not replaced by fixture success.

## Current outcome

Final signed online QuickShot is installed with rollback, matching stable signing requirement, deep/strict verified signature and 144 unchanged support/preferences SHA-256 hashes (`build/quickshot-acceptance-final-install-report.json`; backup `build/app-rollback/20261022-acceptance-final/`). Latest headless suite: **867 passed, zero failures/skips**, wrapper passed (`build/replacement-tests/permission-final/`). Translation completion ownership and narrow clipboard focus corrections are covered. Final build passed (`build/quickshot-final-paste-build.log`). Only diagnostic-helper changes followed the 867-test suite; no production changes followed it.

The user refreshed QuickShot permissions. Launch Services-launched installed QuickShot now reports Screen Recording, Accessibility and listen-events true with correct owned-window pixels (`build/installed-permissions-refreshed.log`). Camera/microphone, captions and Apple/Google generated translation passed. Historical CLI results attributed to Codex remain invalid for QuickShot permission attribution.

Generated system audio passed (`build/replacement-live/refreshed-audio/report.json`): 106,489 decoded samples, 11 matching tone buffers, RMS 0.09858; playable 720×482 recording, 2.2676 seconds, pause/resume and one audio track. Media was deleted; production own-process audio exclusion is unchanged. All seven native interaction checks passed, including scroll capture with 18 wheel events, delta 360, seven strips and height 797 versus viewport 440 (`build/replacement-interaction/refreshed-final/report.json`). This does not certify exhaustive row integrity or every tool gesture. The physical shelf shortcut is user-confirmed.

Installed paste passed: actual generated destination text, focus return and clipboard restoration all true (`build/installed-acceptance-final/paste/report.json`). The sandboxed Launch Services helper argument issue is resolved through generated-only private pasteboard configuration. Final installed capture/audio passed with Screen Recording/Accessibility/listen-events true, 107,704 audio samples, RMS 0.0987035, one track and no diagnostic media retained (`build/installed-acceptance-final/capture-audio/report.json`). The installed repeat passed all six editor checks and safely cancelled scrolling after a foreground change. Earlier same-code scrolling passed seven strips and 18 native wheel events.

Private local recovery archive verified: `/Users/cameroncohen/Library/Application Support/QuickShot Migration Archive/macshot-20261022`, APFS clones of history/Recordings only, 56 files, 8,471,988,990 bytes (`build/macshot-media-archive-report.json`); originals untouched. No preferences or credentials migrated.

Remaining: external cloud account uploads, multiple monitors/spaces, complete capture-mode/tool/gesture coverage and required archived-project reopening. macshot remains installed. No complete parity certification is claimed.

Core local replacement checks pass; broad feature certification remains outside this evidence. Automatic updates are intentionally disabled (local/manual updates), and quick capture intentionally copies with manual editor opening. Removing the app bundle does not require deleting media; the recovery archive is independently verified.
