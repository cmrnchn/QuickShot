# QuickShot current regression results

## 2026-11-07 working tree

`scripts/run-tests.sh --quickshot` executed 890 tests with 1 failure: `LocalizationTests.testNoLocaleHasMoreDiacriticDamageThanItsBudget`. The new scroll-capture strings were still English in ca, cs, es, pt, pt-BR, and sk. Those six locales are translated. `LocalizationTests` then passed 15/15. The other 889 tests were not re-run after that translation.

Updated 2026-10-22. macOS 27.0, Xcode 27.1, arm64. **Core local replacement checks passed; no complete feature-parity certification.**

| Verification | Current result |
| --- | --- |
| Online headless full suite | **867 passed, 0 failed, 0 skipped.** Latest evidence: `build/replacement-tests/permission-final/{summary.json,xcodebuild.log}`; wrapper passed. Includes translation job ownership regressions and the narrow clipboard focus correction. |
| Current build | `build/quickshot-parity-corrected-build.log` records successful signed app build. Final fixture-corrected build also passed: `build/quickshot-interaction-corrected-build.log`. Final build with the paste-launch fallback passed: `build/quickshot-final-paste-build.log`; installed acceptance below passed. |
| Build variant | User authorized online: QUICKSHOT without OFFLINE, network-client entitlement, Google OAuth plus legacy macshot scheme, and imgbb/Drive/S3 code restored. The final signed online app is installed at `/Applications/QuickShot.app`; generated paste and capture/audio passed. |
| Generated feature check | Preserved `build/replacement-features/final/report.json`: PNG/JPEG/HEIC/WebP/AVIF production encode/decode and private clipboard formats passed; 16 drawable tools of 19 entries rendered, QR/pin/thumbnail checks passed. Rendering does not establish complete physical interaction. |
| Native interaction | All seven checks passed in `build/replacement-interaction/refreshed-final/report.json`, including the six editor checks and real scroll capture: 18 native wheel events, clipboard delta 360, seven strips, height 797 versus viewport 440. This establishes growing stitched output, not exhaustive row integrity. |
| Physical shortcut | User confirmed Command-Shift-V opens the shelf. |
| Camera/microphone | Preserved Launch Services report `build/replacement-device/final/report.json`: camera 79 frames at 1920×1080; microphone 188 buffers/96,152 samples in memory. No private media files written. Separate generated system-audio recording passed below. |
| Speech captions | Same report: generated Samantha fixture, 8.91 seconds, 26 recognized words, all four expected keywords passed. |
| Translation | Same report: Apple and Google generated public fixture translated correctly to Spanish azul/verde without crash. Apple double-completion job gate has four passing regressions included in the 867. Other languages remain untested. |
| Accurate OCR | Same generated PNG succeeded after NoSpace/disk recovery: `build/ocr-diagnostic/retry-after-disk-recovery.log`. Earlier stalls are not evidence of permanently unavailable recognition. |
| Generated Studio export | `build/replacement-video/probe/`: edited MP4 H.264 90 frames plus three seconds of AAC; GIF 44 frames over three seconds, fully decoded with ffmpeg without errors. Includes generated text/censor/zoom, undo/redo, background/cursor checks; not a hardware recording test. |

**Permissions resolved:** after the user refreshed QuickShot permissions, Launch Services-launched `/Applications/QuickShot.app` reported Screen Recording, Accessibility and listen-events true, with correct owned-window capture pixels (`build/installed-permissions-refreshed.log`). Historical direct CLI checks were attributed to Codex and remain invalid evidence for QuickShot grants.

**System audio and recording passed:** `build/replacement-live/refreshed-audio/report.json`: 106,489 decoded samples, 11 matching tone buffers, RMS 0.09858; playable 720×482 recording, 2.2676 seconds, pause/resume and one audio track. Generated media was deleted. Only the diagnostic includes its own generated process tone; production own-process audio exclusion remains unchanged.

**Installed paste passed:** `build/installed-acceptance-final/paste/report.json` confirms actual generated destination text matched, focus returned, and the original clipboard was restored. The earlier helper launch failure was traced to omitted arguments and fixed using generated-only private pasteboard configuration. This installed end-to-end result covers that diagnostic change.

The headless scheme compiles app sources without a host app. Use `scripts/run-tests.sh --quickshot` for QuickShot conditions; the current variant is online. Historical 829/1 and 830/0 offline runs are superseded by the 867/0 online result, not additional evidence that the installed app is current. No broad runtime parity claim follows from source compilation.

Final installation passed: stable signature and deep/strict verification, with all **144** existing support/preferences files preserving SHA-256 hashes. Evidence: `build/quickshot-acceptance-final-install-report.json`; rollback: `build/app-rollback/20261022-acceptance-final/`. Final build: `build/quickshot-final-paste-build.log`.

Final installed capture/audio also passed (`build/installed-acceptance-final/capture-audio/report.json`): Screen Recording, Accessibility and listen-events true, 107,704 decoded audio samples, RMS 0.0987035 and one audio track. No diagnostic media was retained. The installed repeat passed six editor checks and cancelled scrolling after foreground ownership changed (`build/installed-acceptance-final/scroll-editor/report.json`). Earlier same-code scrolling passed seven strips and 18 native wheel events. The cancelled repeat is an expected safety guard, not a new scrolling pass.

**Recovery archive verified:** private local APFS clones of macshot history and Recordings only are at `/Users/cameroncohen/Library/Application Support/QuickShot Migration Archive/macshot-20261022`: 56 files, 8,471,988,990 bytes, verified in `build/macshot-media-archive-report.json`. Originals remain untouched. Credentials and preferences were not migrated. The archive is not evidence that QuickShot can reopen every old project.

Remaining: external cloud authentication/uploads, multiple monitors/spaces, complete capture modes, tool/gesture coverage and any required project-reopen checks. Real Terminal scripts remain untested. macshot has not been uninstalled.
