# QuickShot — Figma layout brief

Status: first design pass created in the cmrnchn workspace on 2026-10-22. This is a proposed design, not a claim about installed behavior.

Figma: https://www.figma.com/design/jKUjvHTWa9t34YspJ6l6pe?node-id=2-2

## Direction

Preserve the accepted Linen (#F1EFEA) palette, monochrome accents, and compact floating glass surfaces. Use native system typography (SF Pro where available). Keep desktop content visible around the shelf; show translucency over a synthetic desktop backdrop so glass can be judged honestly. Keep text and controls opaque for readability. Do not upload real clipboard items or personal screenshots to Figma.

## Interaction map

Idle → copy → store locally, without presenting UI.
Idle → Command–Shift–V → shelf → select → copy/paste, edit, or run a chosen workflow.
Shelf → image editor → copy/save → return to previous application.
Shelf → text/script editor → review → explicit Terminal handoff.
Shelf → workflows → configure → preview → explicit run.
Menu → settings → clipboard, capture, shortcuts, storage, permissions.
Capture request → permission check → capture if available; focused recovery if unavailable.
Clipboard-only use must not request capture permission.

## Screen inventory for the first pass

| Surface | Layout | Main action | States |
| --- | --- | --- | --- |
| Clipboard shelf | Centered floating panel, 960 × 248 starting target; one compact search/filter row; horizontal cards; contextual bottom actions | Paste selected item | Empty, populated, search no results, OCR pending/failed |
| Screenshot editor | 1120 × 760 starting target; slim command row; image canvas; tools at the edge; contextual inspector only when needed | Copy | Clean capture, annotations, OCR results, redaction preview, saving/error |
| Text and script editor | 1040 × 720 starting target; content editor; compact transformations; optional run configuration inspector | Copy edited text / Review run | Text, JSON, script, modified, review required, Terminal handoff |
| Workflows | 1080 × 740 starting target; saved workflow list; ordered steps; preview/output pane | Preview, then Run | Preset, draft, invalid input, running, cancelled, completed |
| Settings | 820 × 620 starting target; quiet sidebar; grouped rows; progressive disclosure | Context-specific | General, clipboard, capture, shortcuts, storage, permissions |
| Permission recovery | 480 × 340 starting target; current state; short explanation; one focused action | Open macOS Settings | Unavailable, restart needed, verification failed, granted |

Sizes are design targets, not accepted final dimensions. The script and plain-text modes share a shell; they should not become redundant top-level windows.

## Component inventory

Reuse compatible Figma library assets after discovery. Create only missing local components: glass panel, action button, search field, filter chip, clipboard card, contextual action row, inspector section, settings row, status notice, workflow step, keyboard hint. Use auto-layout, editable text, component instances, scoped variables, shared text/effect styles, and clearly named frames.

## Hierarchy and behavior

- Shelf: item content first; provenance/time secondary. Avoid long OCR queues in the main heading. Put Pin/Delete and less frequent operations in a contextual menu rather than presenting every command permanently.
- Editor: keep Copy primary and Save secondary. Show only controls relevant to the selected tool. Preserve the source capture and make editing state clear.
- Script: keep execution configuration closed until requested. Show the exact script, interpreter, arguments, and working folder in review. No automatic execution.
- Workflows: visually separate Preview from Run. Explain input/output types in ordinary language. Preserve unsaved drafts.
- Settings: keep capture permissions separate from clipboard operation. Offer exclusions and pause without surfacing technical signing details in normal use.
- Permission recovery: do not claim access is granted solely from a visible macOS toggle. Distinguish verification failure, permission denial, and a restart requirement. No unsolicited startup prompt.

## Acceptance

One editable Figma Design file with a flow overview, the six screen families, representative states, and a small reusable component set. Review every composition for clipped labels, alignment, readable contrast, and convincing glass over synthetic content. Link the created file and identify which designs are proposed. No changes to the installed application as part of this design pass.

## Delivered design pass

The Figma review covers the screen map, populated shelf, image and text editors, script editor and review, workflow library and builder, settings shell and section contents, capture overlay, recording setup and HUD, video studio, OCR and pinned previews, permission states, shelf states, and confirmation sheets.

The board uses 10 reusable local components and 82 instances. Structural review found no missing fonts, overflowing auto-layout children, or flattened UI screenshots. Visual review corrected multiline sizing, glass opacity, and long button labels.

Figma blocked imports from its macOS library. SF Pro was listed but marked unavailable by the component renderer, so this design pass uses Inter; native implementation should retain SF Pro. Frames and controls are editable. This is a layout review, not a wired interactive prototype.
