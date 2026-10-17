# QuickShot

QuickShot is the native macshot fork with a local clipboard shelf, content actions,
reviewed script handoff to Terminal, and typed custom workflows.

## Build and open

Run `scripts/build-quickshot.sh`. It prints the absolute path to an ad-hoc signed,
sandboxed local `QuickShot.app`. Open that app in Finder. It uses bundle ID
`com.cameroncohen.QuickShot`, with independent preferences and sandbox storage.
The stock macshot Debug/Release configurations and update feed remain available;
QuickShot does not run the stock updater. No migration or installation replacement
is performed.

Cmd+Shift+V opens Clipboard History (configurable in Preferences). The menu bar
also opens it. Copying does not block or execute anything. Content-sensitive
prompts can be disabled or limited by type in Clipboard Settings. Clipboard
monitoring can be paused and application bundle IDs excluded there.

Local clipboard retention defaults to 500 unpinned entries / 250 MiB. Text is
limited to 1 MiB; encoded images to 32 MiB and 40 megapixels. Pinned entries are
exempt from automatic retention; pinned storage usage is shown in settings.
Concealed and transient pasteboard markers are skipped. Ordinary copied text
may contain secrets; use pause/exclusions when appropriate. Nothing is uploaded
by the new clipboard/workflow subsystem. Existing macshot upload actions remain
explicit operations.

## Screenshots and actions

Copied content and committed captures appear in the shelf. Select an image and
choose Edit & annotate to use the existing native screenshot editor, with the
shelf beneath it. Editable reopening checks the saved payload against the selected
capture; an obsolete/missing editable record falls back to the flattened image.
OCR and sensitive-text redaction operate on the displayed/derived image. Review
redaction results before sharing: local pattern detection cannot identify every
sensitive value.

Text can be edited, copied plain, trimmed, case-converted and saved. JSON can be
validated/formatted. HTTP/HTTPS links open explicitly. File references are not
read automatically. Paste requests Accessibility only when needed; without it,
Copy succeeds and you can press Cmd+V manually. Paste verifies the originally
active app after focus returns.

## Scripts

Select a recognized script, or use Treat as script on ordinary text. Edit the
script, choose a supported interpreter, working folder and literal arguments
(a JSON array of strings, such as `["--flag", "two words", "line\nline"]`), then Review & Run. Unknown shebangs require you to choose an interpreter explicitly. The review shows the exact code/configuration.
Choose a durable folder for the reviewed script and launcher. Terminal runs
outside QuickShot's sandbox with your normal user permissions; each execution
needs a fresh confirmation. Output and exit status appear in Terminal. QuickShot
reports the handoff, not an inferred completion. Cancelling either dialog runs
nothing. Script and launcher files remain available after closing QuickShot.

## Workflows

Load a preset or create a workflow, choose input type and ordered steps, configure
image resize, redaction categories and save folder, then save. Incompatible chains are rejected. Preview
computes real pure transformations and lists effects it skips. Run asks you to
confirm effects and performs steps in order; failure/cancellation stops future
steps and reports earlier completed effects. Saved-path-dependent transformations
cannot be computed in Preview. Script review must be the final workflow step. It stops the workflow as awaiting
review; use Review & Run in the script workspace to confirm an exact execution.
Workflows never auto-execute copied scripts. Unsaved workflow drafts and text/script
edits require a discard choice before navigating away.

## Verification

`scripts/run-tests.sh` runs the repository suite; `--offline` runs the offline
configuration. `MACSHOT_DERIVED_DATA` and `MACSHOT_SOURCE_PACKAGES` isolate build
and package directories when needed. `scripts/probe-quickshot.sh` runs synthetic
native UI/OCR/persistence probes with a separate probe bundle and container, then
copies its snapshots under `build/quickshot-probe/`. It does not start the
clipboard monitor, write to the system clipboard or execute scripts.

Screen Recording for captures and Accessibility for automatic paste must be
granted to the actual QuickShot build by the user. The native probe does not
bypass those permissions.
