# Native Chat reskin

Implementation of the [approved Chat proposal](../chat-reskin-proposal/README.md),
on branch `feat/chat-visual-reskin`, based on main `1531d8231`.

## Scope

Chat uses the native suite's paper, ink, copper and fine outlines. Sent bubbles
have solid neutral surfaces; queued bubbles retain their dashed boundary. The
composer retains its 48-point controls and replaces glass/shadows with an outlined
paper surface. The same shared composer styling applies to Ask Senko's chat panel
in the editors (Docs edits live there; one message is one Senko Edit undo step).

The existing thinking label keeps the assistant's configured Soul name and adds
the Senko mark. iOS Reduce Motion keeps the dots still. Android continues to use
Compose's system-controlled animation scale. No reasoning feature was added.

Rich blocks share outlined surfaces without changing registered heights, content,
permissions or action routing. Document, spreadsheet, image and slide cards keep
native previews and Open actions. Map artwork, terminal output and semantic diff
colors remain intact. Apple Weather's official theme-aware mark and legal link
remain in both the inline and expanded iOS card. Android uses Open-Meteo; its
current card has no visible provider attribution. The Desktop weather captures
are Android captures and therefore do not demonstrate the iOS Apple Weather mark.

Chat retains native message and input typography, including bold/italic Markdown,
system/local size scaling, monospaced code, selection and link handling. Manrope
remains in suite chrome and the thinking label. Text input keeps its native view,
selection snapshot fix and line-growth calculations.

## Behavior boundaries

No composer rules, queues, message storage, streaming orchestration, tool execution,
model selection, memory mutation, preview routing or permission policies changed.
The existing hidden usage toggle and its `ctx`/token values remain; there is no
always-visible statistics strip. Native context menus, image galleries, file
previews and attachment loading/removal remain in their existing owners.

The iOS toolbar host and tool capsule identity gates remain intact. Composer
borders don't intercept touches, and rounded fills are painted inside shapes to
preserve the text-selection snapshot fix. Native navigation and actions retain
their labels and identifiers.

## Review evidence

Native review screenshots are exported to `~/Desktop/Senko built Chat`. The
`Native test states` subfolder contains production SwiftUI views hosted by the
existing characterization tests, in both appearances. Top-level images are full
screenshots from the dedicated running review devices. Conversation contents are
synthetic local fixtures, not results of live provider calls.

Screenshot exports stay local and are excluded from the PR. The complete Desktop
gallery is `~/Desktop/Senko built Chat/index.html`.

## Validation — 2026-10-30

- Android Debug build and 968 Chat unit tests pass (JDK 17).
- iOS simulator build succeeds. The final 78-test selection passed 77 checks;
  the remaining composer snapshot differed only in the bundled skill-creator
  menu description and that item's offscreen frame. Refreshed that single stale
  baseline entry; the full transcript comparison remains enabled. The targeted
  `testComposerStates` rerun passes, completing all 78 selected checks across
  the full run plus that targeted rerun. No assertion or comparison mode was weakened.
- An earlier run of all 78 iOS checks also passed using the existing portable
  behavior comparison. Final native captures retain original transcript/input
  fonts so Markdown emphasis and sizing remain intact.
- Existing coverage exercises composer rules, Chat states, tool sheets, registered
  rich blocks, card actions, weather models, attachment hosting and font settings.
- Native captures include composer drafts/attachments, streaming, queue, menus,
  error/recovery, compact and wide layouts, Browser/Terminal and memory tool states.
  Android fixtures verify budget/document/image/weather rendering and opening a
  terminal result. Screenshots do not establish live-provider correctness.
- `git diff --check` passes. No marketing versions, build numbers, queue/storage,
  model orchestration or tool-execution code changed.

### Manual review limitation

An Android draft/menu smoke test encountered an ANR. The captured main-thread
stack enters unchanged model-catalog JSON decoding and release-rank sorting
(`ModelCatalogDecoder` → `ModelCatalogStore.snapshot` → `ModelReleaseIndex`
→ `ProviderRepository.releaseRankOrder`). Relaunching recovered the review app.
The trace is saved locally as `/tmp/senko-chat-stall.log`. This remains an open
performance finding; do not describe the manual Android interaction sweep as
fully passing. No live provider request or microphone recording was performed.

## Follow-up validation

- Rebuilt Android Debug and forced a fresh run of all 968 Chat unit tests:
  zero failures, errors, or skipped tests.
- On emulator-5582, verified typed-draft preservation through Options and the
  attachment menu, all three attachment sources, light/dark changes, and opening
  and closing a Terminal tool result. No new ANR was recorded during this pass.
  The earlier model-catalog ANR remains an unresolved intermittent finding.
- Screenshot exports are kept locally, outside the PR. The file-preview mock’s
  dimming layer now covers the status bar as well as the conversation.
- Updated `SlidesAskCardTests` to expect `SenkoDesign.error` for the shared Stop
  default and the approved light ember `#AA421D` for Slides. The explicit Slides
  ember override and light/dark contrast checks remain. All 59 tests pass across
  `SlidesAskCardTests` (17), `SlidesAskModelTests` (20), and `SlidesAskTests` (22).
- GitHub Actions could not start the no-OOXML and Slides-strings jobs because of
  the account billing/spending limit. Local equivalents: no-OOXML passes with
  all 10 checker tests; all 38 Slides-strings checker tests pass, but its repository
  scan reports 9 translation-parity mismatches. The same 9 reproduce on a clean
  export of `origin/main` (`1531d8231`); no localization files changed in this PR.
