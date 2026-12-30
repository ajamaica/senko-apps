# Senko Videos: native interface brief

This brief sets the implementation direction for the FilmCraft port. A native
editor is implemented on both platforms; the delivered scope is listed below. It follows the user's request to match the existing Senko
app and the repository's established paper/ink/ember language.

## Context and visual treatment

A person edits a phone clip while seated at a table in daylight, switches to
landscape for a precise cut and later continues on a tablet. Respect system
light/dark appearance using the existing semantic palette. The preview keeps
its own neutral surround so the app chrome does not affect colour judgement.

Use `SenkoDesign.paper`, `surface`, `raised`, `ink`, `secondary`, `ember` and
`line` on iOS; the corresponding Material colour roles in `SenkoTheme` on
Android. Keep restrained ember for the current playhead, selected controls and
primary actions. Use serif headings only in the project library, following
Office. Timeline labels, timecode, numeric values and inspectors use native
system fonts; timecode is monospaced. Reuse tokens, not new near-matching colours.

## Project library

**Videos** is a Home tool with the same compact icon-and-label treatment as
Office and Images. It opens a native project list with a thumbnail, title,
duration and last edit date. Offer **New Video** and **Import Project**. New
projects start empty, never with the FilmCraft desktop demo.

New Video asks for a name and a short sequence preset list: landscape, portrait
or square, with explicit size and frame rate. Advanced sequence settings stay
available. **Add Media** offers Photos and Files, using the platform pickers.
Show import progress and cancellation while copying large files. Distinguish
missing media from a failed project load, and provide **Relink Media**.

## Phone editor

```text
✓ Done                          ( Undo · Redo · Share · ⋯ )
Project title · Saved             0:12 · 1920 × 1080 · 30 fps

+--------------------------------------------------------+
|                    Program preview                     |
|--------------------------------------------------------|
| 00:01:12        |<   ( Play )   >|           00:12:00  |
+--------------------------------------------------------+
( + Media )                       Ripple  -  +  Fit
---------------------------------------------------------
        0s    |    1s    |    2s    |    3s
Aa   V2  [ title (plum)          ]
film V1  [ clip A filmstrip ][ selected clip B filmstrip ] [+]
wave A1  [ linked sound, olive with waveform            ]

clip B.mov        Split  Trim  Speed  Volume  Effects ...
Media   Clip   Split   Effects   Audio   Tools
```

The monitor and the transport are one rounded **viewer panel**: the picture on
top, a 48 pt/dp bar under it with the playhead's timecode leading (ember,
monospaced), previous frame, Play and next frame in the middle, and the
sequence's length trailing (secondary). Under it the timeline panel starts with
its pinned toolbar, then the ruler and the tracks. The context bar (the
selected clip's name and actions) sits above the tool strip and shows only
while a clip is selected. An empty project shows a quiet film glyph in the
picture and a dashed **Add media** slot on the first video lane instead of
clips.

Keep transport controls at least 44 points / 48 dp and give icon-only controls spoken
labels. Pressing a clip selects it; pressing an empty ruler seeks. Provide
frame-step buttons and numeric timecode entry as alternatives to gestures.
Pinch changes timeline scale around the playhead, not around a random origin.
Horizontal scrolling pans time. Track headers stay visible during timeline
scrolling. Linked video/audio selection mirrors the actual Rust state.

The preview and timeline remain visible while editing. Choosing a tool replaces
an inline lower inspector where space allows. Use an expandable native sheet
only when the phone's available space requires it; large text may use a full
inspector route. Provide a persistent way back to the timeline. The title/More
menu owns rename, project settings, recovery and project sharing; see
[Chrome (V2)](#chrome-v2).

### Mobile workspace layout

On phones, keep the viewer panel (preview and its transport bar) above a
separately scrolling timeline. The timeline panel's toolbar stays put while the
tracks scroll under it. A persistent, horizontally scrollable tool strip opens
Media, Clip, Split, Effects, Audio and Tools, and the context bar above it
carries the selected clip's actions. Share (export) and history live in the
header capsule.
On iOS, Clip, Editing tools, the Title and Transition panels and every form open
in the studio shell's tool panel (see [Tool panel (iOS)](#tool-panel-ios)); Media
stays a sheet, which can expand and uses the large detent at accessibility text
sizes. On Android, Media and Clip open as panels with an `EditorPanelHeader` and
tool forms follow [Form-panel hosting](#form-panel-hosting).

Portrait previews grow with the width, up to a 16:9 frame or 40 % of the
height. Phone landscape places the preview beside the timeline and moves the
tools to a side rail, as Images does, so the timeline keeps its height; the
preview is never taller than a 16:9 frame of its column. Landscape has no
context bar: Split, Duplicate and Delete join the timeline toolbar, and Speed
and Ask Senko for the clip are rows in the Clip sheet. The wide arrangement
(see [Layout rule](#layout-rule)) puts the tool column, the viewer panel and
the inspector above a timeline panel that fills the remaining height. Large
text switches to a vertically scrolling workspace: track headers, rows and the
ruler grow with the text, the viewer bar puts the two timecodes on a row above
the transport buttons, and on iOS the tool strip, the toolbar and the transport
stop growing at the largest standard size and offer the large content viewer
instead. Timecode omits hours for sequences under an hour and always reads as
Western digits, left to right.

Track labels remain outside horizontal timeline scrolling. Fit timeline measures
the visible track area. The ruler labels whole seconds (or frames when zoomed
in), seeks on tap or drag, and carries an ember playhead handle across the
tracks. VoiceOver and TalkBack adjust the playhead head one frame at a time (see
[Timeline](#timeline)); frame-step buttons sit
either side of a prominent Play button. Undo, Redo, Share and ⋯ share one
trailing capsule, matching Photos. Media, Clip and Editing tools share the
grouped settings-list style under one header row. Hold a clip before dragging it to move it, so ordinary
horizontal scrolling does not also move clips.

### Touch controls

| Surface | Native interaction | Engine work |
| --- | --- | --- |
| Clip edges | Visible handles with 48-point hit regions | Regular/ripple trim; exact frame delta |
| Trim inspector | In/Out, duration, frame steppers, trim mode | Regular, ripple, roll, slip and slide |
| Clip body | Drag preview; commit on release | Move or insert, linked selection and snapping |
| Split | Split selected clip(s) at visible playhead | `sequence.addEdit` |
| Effects | Searchable named effects, Add, enable, reorder | Real effect instances, not visual-only filters |
| Effect parameters | Sliders, switches, choices, colour/point controls | Typed parameter metadata from effect definitions |
| Colour | Basic correction, curves, wheels, secondary and scopes | FilmCraft grading and real rendered scopes |
| Keyframes | Diamond controls and accessible frame navigation | Animated parameters, interpolation and graphs |
| Titles/captions | Text editing with timing and style controls | Real graphic/caption objects and format IO |
| Audio | Gain, mute, solo, fades; mixer on expanded route | DSP, automation and sample-accurate mixing |
| Export | Format, dimensions, frame rate, range and destination | Validated background job, progress and cancel |

No raw command-ID field or JSON text editor is a substitute for these controls.
Let enablement explain context such as **Select a clip to add an effect**.
Disabled hardware-only formats explain their actual device limitation.

## Tablet, landscape and foldables

```text
Tools | Program monitor                    | Media | Properties | History
      |------------------------------------|  Import from: Photos Files Record
      | 00:01:12   |<  Play  >|   00:12:00 |  Project media / clip header,
      |                                    |  Sound, Timing, Effects rows
------------------------------------------------------------------------------
( + Media )  Split Duplicate Delete     Ripple  -  ====o====  +  Fit
------------------------------------------------------------------------------
                Multi-track timeline with fixed track headers
```

Use actual available pane width, safe areas, keyboard and display-feature bounds,
not a device-name or portrait/landscape guess. Show media and inspector panes
when they leave useful width for monitors and the timeline. Source/Program may
be a native toggle on compact layouts and two monitors side by side when wide.
An unfolded device is not automatically wide enough for three panes.

Never place a trim handle, playhead, preview or primary action under a separating
hinge. For a vertical hinge use one pane for preview and the other for the
timeline/inspector; for a tabletop horizontal hinge keep preview above and
controls below. Keep one logical session and preserve selection, zoom, scroll
and in-progress edits through resize/fold changes.

### Wide (V4): tool column, monitor, inspector

An iPad, an unfolded Duo or an open Fold that is wide by the [layout rule](#layout-rule)
gets, from leading to trailing:

- **Tool column** (60 pt/dp, inset 12, rounded, 52 pt/dp tiles): Clip, Split,
  Effects, Audio, Tools. The active tool gets a raised tile and an ember tint.
  There is no Media tool; the inspector's Media tab replaces it. Clip selects
  the inspector's Properties tab. (The landscape rail stays 80.)
- **Monitor column** (`w − 60 − 320 − 48`): the viewer panel, its monitor
  (`max(120, min(0.55h − 48, column · 9/16))`) over the 48 pt/dp viewer bar,
  centred in a top row `max(monitor + 48, 0.5h)` tall, so the inspector beside
  it has room for a form even when the monitor column is narrow (an unfolded
  fold).
- **Inspector** (320 pt/dp; Android `min(320, w − 60 − 48)`, `videos.inspector`):
  tabs **Media | Properties | History** (the shared kit's `EditorPanelTabs`, the
  same tabs as Photos). When any tab title can't fit its share whole (German
  "Eigenschaften" at 320), every tab puts its icon above its title in a caption
  size instead of cutting a word. As a project opens, the inspector shows the
  tab last chosen for that project in this session, else **Media** for a
  project with no clips, else Properties; a fold, unfold or rotation never
  re-applies this. Opening a form still selects Properties.
  - **Media:** an "Import from" row of three icon-and-label tiles (Photos,
    Files, Record; Record is the voice-over recording), then "Project media"
    with the imported items, or a dashed box saying imported clips, photos and
    sounds are kept there. Create (Color clip, Title) and Relink missing media
    follow.
  - **Properties:** the open form (a command form, the Title panel, the
    Transition panel or Editing tools); with none open, the selected clip's
    Clip list; with nothing selected, the **project summary**
    (`videos.inspector.project`): name, size, frame rate and length, and a
    Project settings button that opens the existing settings form.
  - **History:** the [History list](#history-v4).
- **Clip list** (the Clip sheet on phones, Properties in wide): a header with
  the clip's first filmstrip tile (or its timeline colour), its name and where
  it sits (`V1 · 00:07:00 – 00:16:12`, left to right in every language; the
  header wraps rather than cuts at the largest text sizes); then **Sound**
  (Volume slider in dB when the clip has sound, Audio gain), **Timing** (Speed
  slider in %, Speed options, Trim) and **Effects** (the applied effects, each
  opening its controls, and Add effect). The sliders write one undo step on
  release; Volume writes the linked sound's clip, so it works with Linked
  Selection off. Then Ask Senko, Move, Split at playhead, Fit to frame, the
  title, the one-frame nudges, Masks and Delete, as before. Opacity and Scale
  are not inline rows (no single existing write covers them).
- **Timeline** under the top row, at full width. Its toolbar carries Split,
  Duplicate and Delete for the selected clip and a zoom slider; there is no
  context bar in wide.

Forms open in Properties beside the preview, not in a sheet, so the monitor and
the timeline stay in view. Opening any form selects Properties; closing it
returns Properties to the clip and keeps the tab. Share stays a sheet. History is
a tab here, so the ⋯ menu has no History item in wide.

### Tool panel (iOS)

On phones, a folded fold and tabletop, a form takes the place of the timeline,
its toolbar and the clip bar: directly above the tool strip, under the transport.
The preview, the transport, the strip and the side rail stay in view. In wide the
same form is in the inspector's Properties; in landscape it stays a sheet.

- **Header:** the shared `StudioPanelHeader`. A form that changes the project
  only when asked has Cancel and Apply (`studio.panel.cancel`,
  `studio.panel.apply`); one whose settings act at once (Clip, Title, Transition,
  Editing tools) has Close (`studio.panel.close`). A page of Editing tools puts
  its own title in the header, with Back (`studio.panel.back`). The header is the
  same row in the wide inspector and in landscape's sheet.
- **Closing:** Close, or the strip's selected tool again. The strip opens another
  tool over the form, until the form holds a change not applied yet; then only
  Cancel and Apply leave it. After either, you are back where the form was opened.
- **State:** the values typed, the open page of Editing tools and an open Title
  live with the project, so folding, unfolding and rotating keep them.
- **While a form is open** its clip stays selected: the preview handles of other
  clips and the hardware keys for the clip wait.
- **Undo and Redo** wait while the form holds a change or text being typed.
- **What is typed** belongs to the clip, effect, mask, keyframe or transition it was
  typed for. A fold, a rotation and an alert keep it. Anything else that takes its
  field away (another inspector tab, Exact values closed) ends it: Clip, Title and
  Transition write it, a form takes it among its changes. Another effect, mask,
  strip or keyframe picked in the form drops it with the form's other changes.
- **Errors** show over landscape's sheet, and the form stays.
- **Typing:** the row typed in stays above the keyboard. The monitor and the panel
  keep 120 each while they fit; on shorter windows the monitor gives way.

### Tabletop (V4)

A half-open fold whose crease leaves at least 160 pt/dp above and 140 below it is
**tabletop**, whatever the width and text size. Tabletop is checked before wide
and landscape:

- **Upright half:** the title line sits inline in the header, and the monitor
  fills the half from 12 below its top to `crease − 8`.
- **Flat half:** from `crease + 8`, the viewer bar (the monitor's panel is split
  at the crease: the picture above, its 48 pt/dp bar below), the timeline
  panel, the context bar and the tool strip. No preview handle, playhead or timeline row lies within
  8 of the crease.
- **Typing** (keyboard up): the line between the halves moves to
  `min(crease, max(160, visible − 220 − 8))`. The flat half keeps 220 above the
  keyboard (Photos' `TABLETOP_TYPING_ROOM`), and the preview never shrinks under
  a 160 floor while typing, even if that leaves the flat half less than 220.
  Photos' 220 rule alone would collapse the preview on a Duo.
- **A short flat half scrolls:** at accessibility text sizes, or when the flat
  half at rest is under 236 (viewer bar 48 + 12 + context bar 48 + strip 64 +
  timeline toolbar row 64), the viewer bar and timeline scroll under the fixed
  monitor, the timeline's toolbar with them. The context bar and strip stay
  pinned, and notices show inline.
- **Forms and sheets:** on iOS forms are in the tool panel, in the flat half. The
  Media sheet, and on Android forms, Editing tools and the Clip panel too, are no
  taller than the flat half, so their top lands at `crease + 8` and the whole
  preview shows above them.
  - **iOS:** one detent, `area − flatTop − 8`, because a partial sheet floats
    8 pt over the bottom inset on iOS 27.1.
  - **Android:** the bottom form panel is capped at `area − flatTop`, never
    under 120. On a very small flat half that 120 floor can reach over the
    preview.
  - Both take the cap from the resting split, so typing never resizes a sheet.
    While the keyboard is up, Android clamps the panel to `visible − flatTop`
    and scrolls its content, so the preview is never covered.
  - The History, New video and Share sheets are not capped yet on either
    platform; they can cover the preview in tabletop.
- On Android the keyboard can cover the context bar and the tool strip while
  typing, as it does in compact.

### Landscape phones

Landscape on phones is the 42 % column (the viewer panel) beside the timeline
panel, plus the 80 pt/dp rail. Its forms open in the sheet on iOS and in the
360 dp side column on Android. Since the editor polish it has no context bar:
the timeline toolbar carries Split, Duplicate and Delete, and the Clip sheet's
list has Speed and Ask Senko rows. With Ask's sheet collapsed at the
workspace's foot the monitor gives up room: on iOS by the formula in
`VideosLayout`; Android keeps its own 68 dp allowance (12 + bar 48 + 8,
`LANDSCAPE_ASK_TRANSPORT_ROOM`), so its monitor is up to 44 dp taller there.

### Changing mode keeps the session

Folding, unfolding, rotating or any other mode change keeps the project, the
selection, the playhead, the timeline zoom and leading frame (both on the model:
`timelineZoom`, `timelineLeadingFrame`), the open form with its values and
pushed page, a typing session, the eyedropper and the inspector tab:

- **Entering wide** with a sheet open moves its content inline. A form or Editing
  tools goes to Properties, History becomes the History tab, and a Media or Clip
  panel closes and selects its tab.
- **Leaving wide** puts a form or Editing tools back in its sheet with its values,
  page and typing. The History tab is remembered, but the History sheet does not
  reopen.
- **Teardown belongs to the model.** A form is closed by the model, through the
  open form's generation (`selectedCommand` / `toolsOpen`), never by a view going
  away. A sheet that closes because the layout changed therefore never ends the
  form or its preview shapes; on iOS only the form's owner can end its shapes
  (`endPreviewShape`).
- The monitor, transport and timeline are the same views in every arrangement:
  only the layouts around them change, so a fold never rebuilds the timeline.

## Chrome (V2)

On iOS the editor is on the studio app shell ([senko-style.md](senko-style.md), "Studio app shell"): the shell draws the
bar, the title and its Project menu (which has what Share and ⋯ had, but for Audio mixer and Editing tools, the strip's
Audio and Tools), the tool strip, column and rail. `VideosShell.swift` says what goes in them. A form's sheet closes when
the title opens the menu. Android has the editor's own header until it moves too:

- **Leading:** an ember **Done** (`videos.editor.done`). It shows the checkmark
  and the "Done" label when `EditorHeaderRules.doneShowsLabel` says the label
  fits (always on wide and landscape); otherwise the checkmark alone, with an
  accessibility label and tooltip.
- **Trailing capsule:** **Undo · Redo · Ask Senko · Share · ⋯** (V5), one
  surface pill on both platforms (Android: the kit's `EditorHeaderCapsule`,
  radius 24 with a 4 dp inset at each end, which the header rules count; Photos
  uses the same capsule). When the header is narrow, Redo folds into ⋯ as its first item
  (`videos.menu.redo`). Share and Ask Senko never fold. The header width is the
  window width less the safe-area insets (Android: the editor pane width).
  Ask Senko is the Senko mark in ember (`videos.ask`) on phones; when the bar is
  600 pt/dp or wider (`VideosChrome.showsAskPill`) it is an "Ask Senko" pill
  (mark and label, ember on a 12 % ember capsule). See [Ask Senko](#ask-senko-v5).
- **Share menu:** H.264, ProRes, Motion JPEG, DNxHR, GIF, WAV, then
  "Project with media". On an empty sequence the rendered formats are disabled
  under "Add a clip to export a video". Android then asks Share or Save to Files.
- **⋯ menu:** Redo (when folded), Rename…, Project settings…, Audio mixer,
  Editing tools, Relink media (n), divider, Delete Video… (confirms).
- **Title row:** tap the title to rename (80 characters, cut by whole
  graphemes). Beside it the save state **Saved / Editing… / Not saved** in the
  secondary ink (Photos' color for every state); "Editing…" shows only for work
  that changes the project, never for playhead moves. Then
  `duration · W × H · fps` (h:mm:ss from one hour; 29.97 kept as is). On compact
  layouts the row sits under the header, on one line when title, state and
  detail all fit whole, else with the detail on a second line. On wide and
  landscape it joins the header line.
- **Banners:** "Updated by Senko" carries the Senko mark (never sparkles), an
  Undo and a dismiss; it leaves after 6 s (each new agent step resets the
  timer) or on any own edit. Its Undo takes back the agent's whole run, every
  agent step since the banner appeared, in one History jump (V5; see
  [Banner Undo](#banner-undo-for-an-agent-run)). It works only while the agent's
  revision is still current. Transfer, progress
  ("Working · n %") and Senko notices float on an opaque r16 card over the
  monitor's column only (wide windows: between the tool column and the
  inspector; landscape: the 42 % monitor column; tabletop: the upright half,
  8 below the monitor's top; never over the rail, the tool column or the
  inspector) so the timeline keeps its height; the voice-over banner
  pushes. Large-text compact layouts show notices inline instead.

## Controls

One control language on both platforms, driven by
`src/shared/videos/ui/command-labels.json` (titles, icons, parameter order,
ranges, choices) and the engine's effect `paramInfo`:

| Value | Control |
|---|---|
| Number | Slider on the soft range (`softMin`/`softMax`, step from `decimals`); tap the value to type an exact number, clamped to the hard range; the track widens to include the current value |
| Angle | −180…180 ° slider, typed up to ±36 000 ° |
| Choice | `VideoMenuRow`: label · ember value · chevron, current choice checked |
| Toggle | `VideoToggleRow` |
| Color | Swatch row + Custom… + eyedropper (pick from the paused preview) |
| Point / wheel | X/Y sliders bounded by the frame or source (`bound`) / −1…1 |
| Time | `VideoTimecodeField`: −/+ frame steppers, typed timecode or frames, Use playhead |
| Text | Text well |

On Android, forms use an `EditorPanelHeader` (`videos.panel.header`,
`videos.panel.close`) and an ember Apply or Create (`videos.panel.apply`) at the
bottom; on iOS the [tool panel](#tool-panel-ios)'s header has Cancel and Apply,
for a create form too. Edit forms keep Apply disabled until something changes
(on iOS, text being typed is a change); a create form can be applied as soon as
it opens. On iOS Apply takes the number still being typed, or stays at a field
whose text isn't a value and says so; closing a tool that writes at once (Clip,
Title, Transition) writes the number still being typed. A number field left with
the text it showed writes nothing. A menu whose choice doesn't fit beside its label puts the choice under
it on up to two lines. Pan's slider fills from its centre.
Validation notes use the error tint. The raw catalogue ("All editing commands")
keeps its generic forms. New video: name well, Landscape / Portrait / Square
chips (12 % ember fill when selected), frame-rate menu, ember Create. Targets are
44 pt / 48 dp; radii 10 for controls, 12 for floating toolbars and cards. Every
button has an icon; see [icons and ids](videos-ios/icons.md).

## Colors

- **Ember `#AF451F`** (`SenkoDesign.ember` / Android `primary`): Done, Apply,
  Create, the playhead, the selected tool (ember glyph and label on a 12 % ember
  fill), menu values and the default color of every new color clip and title
  (iOS app, Android app and the adapter default).
- **Ink** for tool icons and labels; **secondary** for the save state and
  disabled controls (secondary at 45 %).
- **Error tint `#B3261E` light / `#F2B8B5` dark** (`SenkoDesign.error` on
  iOS, `colorScheme.error` on Android) for validation notes and destructive
  actions (delete clip / mask / keyframe, remove point / entry / vertex, discard
  recording, the library's swipe Delete). No system red, except the system
  menus and alerts iOS draws itself.
- **No olive.** Android never shows Material's `secondaryContainer` /
  `onSecondaryContainer`, `FilledTonal*`, `FilterChip` or default-colored
  `SegmentedButton`/`Slider`; sliders set ember/outline colors explicitly, the
  shared kit's `EditorSliderRow` (Custom… colour dialog) included.
  `VideoColorsSourceTest` scans `videos/` and `ui/editor/` to enforce this. No glass/blur chrome, no blue AI
  styling, no sparkles.

## Layout rule

Both platforms share `VideosLayout.mode(width, height, largeText, crease)`, pinned by
`src/shared/videos/ui/layout-cases.json` (read by the Swift, Kotlin and Rust tests):

- **Tabletop** first, when a half-open fold's crease leaves ≥ 160 above and
  ≥ 140 below, at any text size (see [Tabletop](#tabletop-v4)).
- **Wide** when `w ≥ 700` and `h ≥ 480` and the text is not an accessibility
  size (Android font scale < 1.5): the tool column, the viewer panel
  beside the inspector, and the full-width timeline below (see
  [Wide](#wide-v4-tool-column-monitor-inspector)).
- **Landscape** when `w > h` and `h < 480`: a 42 % monitor column beside the
  timeline panel, plus the rail.
- **Compact** otherwise: the viewer panel (monitor `compactMonitorHeight`,
  which keeps the timeline's least room for the text size, over the 48 pt/dp
  bar), a timeline panel that fills the height, the context bar while a clip is
  selected, and the scrolling tool strip at the bottom. Strip labels never
  compress: the strip fills only when every label fits whole, else it scrolls.

The height the mode is chosen for is the visible height plus the on-screen
keyboard's (`layoutHeight(visible, keyboard)`; iOS counts a bottom inset over
100 pt as a keyboard). Typing never changes the mode: an iPad stays wide, and a
fold stays tabletop. DEBUG seams for tests and tours:

- iOS: `-videosDebugWideMinWidth <pt>`, `-videosDebugKeyboardHeight <pt>` (it
  steps aside while a real keyboard is up), and
  `-debug.hingePosture partiallyOpen` with `-videosDebugTabletopAnyWindow YES`
  (the crease is the window's midline).
- Android: `VideosLayout.wideMinWidthOverride` and `debugTabletopAnyWindow`.

The timeline sits on a raised panel (`raised@0.45` / `surfaceContainerHigh@0.45`,
r12, id `videos.timeline.panel`).

## Form-panel hosting

Tool forms open inside the editor rather than in a modal window, so the
monitor stays tappable for the eyedropper:

- **Phone (compact):** at the bottom. Android: an in-editor bottom panel
  (`videos.panel`), at most 66 % of the height (45 % while sampling).
- **Wide (V4, both platforms):** the inspector's Properties tab, beside the
  monitor (see [Wide](#wide-v4-tool-column-monitor-inspector)). Android draws
  its one form host (`VideoFormPanel`) over Properties' slot, so a mode change
  keeps the form's values, typing and eyedropper. Another tab parks the form;
  system Back with a form open, parked or not, cancels it.
- **Landscape (Android):** a 360 dp side column at the editor's end
  (`VIDEO_FORM_COLUMN`); the workspace reflows beside it, so the monitor is
  never under the form.
- **Tabletop (V4):** the sheet or bottom panel no taller than the flat half (see
  [Tabletop](#tabletop-v4)).
- **iOS landscape:** a medium/large sheet (large only at accessibility
  text sizes) that drops to medium and allows background taps up through medium
  while sampling, so the monitor above it stays tappable.
- A dim scrim closes the form, except while the eyedropper is armed. While
  sampling, presses outside the monitor and the form end sampling; Back/Esc
  cancels sampling first. The monitor shows an ember frame and a prompt capsule
  with Cancel (`videos.preview.sampling`, `.cancel`).
- **Preview-mode host (V3).** Forms that are edited on the preview — Mask
  controls on a clip that has a mask, Effect controls for an effect with a point
  parameter, the Title panel and the Transition panel — open without a scrim. On
  Android the phone panel opens at 45 % of the height from the first frame
  (`VideosModel.formShowsPreview`); on iOS the sheet allows background
  interaction up through medium. Only the monitor, the transport, the form and
  the header's Done and capsule take presses (Android `formGuard`; iOS turns
  off hit testing on the media column and the rail). Share and ⋯ are disabled
  while any form is open, and Done closes the form before the project.
- **Timeline under a form.** On tablets and wide windows the timeline stays in
  view beside or behind the form: the playhead head and the ruler still scrub,
  while select, trim, move, the "+" chips and transition chips are gated
  (`editsLocked`), and so are the toolbar's "+ Media" and clip actions. On
  phones the form covers the timeline, and the context bar is hidden while a
  form is open.

## Preview and timeline interaction (V3)

V3 of the suite UI design (Preview, Timeline, phase 3). This section records the behaviour as
built on both platforms; ids and icons are in [icons and ids](videos-ios/icons.md).
The Ask Senko chip and menu row were added in V5 ([Ask Senko](#ask-senko-v5)).

### Preview handles

- **Data.** The adapter's host-only op `overlays` (action 17,
  `{op:"overlays", time}`) returns, for the playhead, every visible title or
  graphic layer and clip: `quad` (on-frame corners), `matrix`, `parent`,
  `pivot`, `position`, `anchor`, `scale`, `scaleWidth`, `rotation`,
  `animated{position,scale,rotation}`, the position keyframe `path`, plus
  `locked` (pinned or rolling layers) and `adjustment` (adjustment-layer clips).
  It is read-only: no render, no revision bump. Hosts read it off the main
  thread only while paused, cache it by (revision, playhead) and drop stale
  replies. The agent contract (`docs/VIDEOS_AGENT.md`) is unchanged.
- **Geometry** is one shared helper per platform (`VideoPreviewGeometry`),
  pinned by `src/shared/videos/ui/preview-geometry-cases.json`: the aspect-fit
  picture rect, hit testing (inside wins, else the nearest outline within the
  22 pt/dp slop; taps outside the picture hit nothing), handle placement (tiny
  or thin boxes spread so handles stay 24 apart; the knob 24 beyond the top edge),
  snapping, scale, rotation and moving through the parent's inverse.
- **Show.** Handles show only while the player is paused, the item is on the
  picture, no scrub frame is showing and the overlays were read at the current
  playhead. They are the editor kit's transform box (`EditorTransformBox`,
  lifted from Photos): a 2 pt/dp ember outline with a paper halo, 12 pt/dp paper
  corner dots with a 2 pt/dp ember ring, and a filled ember rotate knob on a
  stem. Videos draws the corners and the knob only (no edge handles). The chip
  row sits under the box (iOS 22 pt, Android 8 dp, the Photos metric of each
  platform) and moves above the box or the knob when it would leave the picture:
  a size chip (`W × H px`, `editor_dimensions`), then the keyframe diamond. The
  diamond is a button above the monitor's gesture, so its square never comes
  within a handle's 22 pt/dp hit circle (the spread corners and the knob): on a
  small box (a phone's title) the row drops below every handle's circle, else
  rises above it, else slides sideways; when nothing fits only the chip shows.
  A corner drag always scales, and a corner tap never keys.
- **Timeline selection.** Selecting one clip on the timeline selects it on the
  preview too (a title clip: its first text layer), so a paused preview shows its
  handles and the context bar (or the toolbar's clip actions), the handles and
  the diamond act on the same clip;
  clearing the timeline selection clears it. Only a change of the timeline
  selection counts: a tap on empty picture still clears the preview's target, and
  the selection a project opens with shows nothing until something is picked. A
  tap (or VoiceOver/TalkBack activation) on a clip tile is always a pick: the
  preview follows it even when that clip already was the selection, so the
  opening clip, or one whose handles a tap on empty picture put away, shows its
  handles again from the timeline. A mask or point target, or a title being
  typed, is left alone.
  "Updated by Senko" hides while handles show; transfer and progress banners
  stay.
- **Tap.** A tap selects the top-most item under the finger (layers first, then
  their clip's box, higher tracks first; adjustment clips are never hit). The
  handles appear at once; `timeline.select` follows 0.3 s later if the clip was
  not selected. A second tap within 0.3 s and 44 pt cancels that select and
  plays or pauses. A tap on nothing clears the target. A tap before the overlays
  were read at the current playhead and revision (right after a frame step or an
  edit) selects nothing; it still counts toward a double tap.
- **Drag.** Grab order: a corner (scale) or the knob (rotate) of the selected
  item, else inside its box (move), else any hit item, which becomes the target.
  While the finger moves only the outline moves; there is no engine call and no
  render. Move snaps the box's edges and centre to the picture's edges and
  centre and to the 10 % title-safe inset within 6 pt/dp, drawing 1 pt/dp
  dashed ember guides inside the picture. Scale is aspect-locked about the pivot
  (1…10 000 %); rotation sums per-sample steps and snaps to a right angle within
  3°. While scaling or rotating, a pivot dot and the starting outline at 30 %
  show, and the chip reads `150%` or `45°`.
- **Commit.** Release sends exactly one command (plus the deferred select when
  needed), so one gesture is one undo step: layers
  `graphics.set {clip, layer, props:{position|scale|rotation}}` (a non-uniform
  layer scales `scale` and `scale_width` by the same factor), clips
  `effects.setParam {clip, effect:"motion", param, value}`. An unchanged value
  sends nothing. The moved outline stays until the next revision's overlays
  arrive; a commit that is not written (refused while recording, an engine error)
  puts it back at once. Starting playback, or any revision change during the
  gesture, cancels it with no write. A release queued behind other work is dropped
  if another edit (the agent's) lands first: its absolute value would overwrite
  that edit.
- **Own-revision rule (V4).** A gesture or commit is judged against the
  revisions the model made itself, not the snapshot's latest revision.
  `VideoOwnRevisions` records one unbroken run of the model's own +1 steps:
  its commits, its deferred `timeline.select`, and a title's `graphics.setText`
  settle. The engine adds exactly one revision per command. A gesture stands
  when its revision is current, or lies inside that run and the run ends at the
  current revision.
  - So a quick follow-up drag right after the model's own commit or select is
    kept.
  - An agent edit, a background job or a History jump makes a bigger jump. That
    breaks the run, so the commit drops and the drawing reverts.
  - The run is cleared on open, create and close.
  - While a gesture commit is pending its outline stays held, and no new drag
    starts until the commit lands. Pinned or rolling layers show the box and chip but no
  handles and no drag. A clip whose Motion scales its width apart gets the knob
  but no corners.
- **Animated properties.** Hosts send the plain value; the engine writes a
  keyframe at the playhead when the property has keyframes. A layer with
  animated position shows its motion path: a 1 pt/dp ember line with 6 pt/dp
  dots for the keyframes, with a halo. The keyframe diamond (`diamond` /
  `diamond.fill` on iOS, the kit's rhombus glyph on Android) is filled when the
  property has a keyframe at the playhead, and toggles one with
  `effects.addKeyframe` for the property the last gesture edited (position by
  default; both scales after a non-uniform scale).

### Masks and effect points on the preview

- **Masks.** Mask controls (and Create mask once it succeeds) put the selected
  mask on the preview: its path as a 2 pt/dp ember line with a halo, 12 pt/dp
  vertex dots (the selected one filled ember) and, on the selected vertex, 8
  pt/dp tangent dots on 1 pt/dp lines. Tangents shorter than 4 pt/dp are neither
  drawn nor hit; when a tangent and a vertex are both in reach the nearer wins.
  Dragging a vertex or tangent sends one `masks.moveVertex {…, handle, to}` (a
  tangent mirrors its partner, as the engine does); dragging inside the path
  sends one `masks.translate {…, delta}`. Values are source pixels through the
  inverse of the clip's matrix and the picture fit.
- **Effect points.** Effect controls draw every point parameter of the effect
  as a 24 pt/dp ember crosshair with a 12 pt/dp paper centre dot; a drag sends
  one `effects.setParam` in source pixels and focuses that parameter. Offsets
  (Move's Offset From/To and the like) and Motion's Position stay plain fields.
- **Exact values.** The numeric fields these replace (Create mask's centre and
  size, the point parameters) sit in a collapsed "Exact values" disclosure
  (`videos.form.exactValues`, `number` / `Numbers`), remembered for the session.
  While a mask or points are on the preview, layers and clips are not hit.

### Title editor

- **Add Title** (Media ▸ Title, `videos.media.title`; the wide layout's media
  column is `videos.mediaColumn.title`) sends
  `graphics.newText {text: "Title", position: frame centre, size 96, 5 s, at the
  playhead}`, selects the new layer, opens the Title panel and starts typing on
  the preview with the placeholder selected. The curated `graphics.newText`
  form is gone; the raw catalogue keeps it.
- **Inline typing.** A tap on a title that is already selected starts typing
  after the 0.3 s double-tap window (any further tap cancels it). The field
  (`videos.preview.titleField`) replaces the handles over the title: an opaque
  black well, 2 pt/dp ember outline, white text sized like the rendered text
  (12 pt/sp minimum), anchored at the layer's baseline point and following its
  alignment; the caret, selection and handles use the light ember `#FFAB7D` so
  they read on the black well; with an ember ✓ Done (`videos.preview.titleDone`). Return, Done, a
  tap on the monitor or a drag on it ends typing.
- **One session, one undo step.** Text is sent with `graphics.setText` after a
  0.4 s pause in typing, through one serial title queue so an older text never
  lands after a newer one. The first send of a session is `merge:false`; later
  sends are `merge:true` only while the revision has not moved since this
  session's own send landed. Any interleaved edit (a panel change, a select,
  another command) resets that, so the next send is `merge:false` again.
  FilmCraft merges into whatever "Edit Text" step came before, so this is what
  keeps two sessions as two undo steps. The end of a session sends only text
  that differs from what was sent; an empty title deletes the layer
  (`graphics.deleteLayer`) as its own step.
- **Ending the session first.** Every playhead or edit path settles typing
  before it acts: Play, frame steps, ruler tap and scrub, the playhead head
  (and its VoiceOver/TalkBack adjust), Undo, Redo, the banner's Undo, Done,
  timeline selects, trims, moves, transitions, the clip actions, the tool strip's
  and the Clip panel's Split, Delete, Fit and nudges, Place, every form's Apply,
  Add Title, the keyframe diamond and the preview's commits. Controls go through
  one choke point (`VideosModel.runEdit` / `runAllEdits` on both platforms; the
  preview's `runPreviewSteps` / `runCommit`). Pending text is sent once, then
  the action runs, so a Split right after typing cuts a clip that already holds
  the text. Redo runs only if the redo stack survived the typing's own step. A
  send the engine refused leaves no cached text behind: the next session starts
  from the snapshot's.
- **Title panel** (`videos.panel.title`, pseudo-command `videos.title` in the
  form host, header `textformat` / `Title`): Text (the same session as the
  inline field), Font (`fonts` host op), Style, Size (8…400 px), Color (kit
  swatches, eyedropper, Custom…; writes `fill_color`, debounced 0.4 s), Alignment
  (left / centre / right glyphs), Background toggle plus Background color, and
  Duration (0.5…30 s, `timeline.trim {edge:"out"}` in whole frames). Each
  control writes one prop; sliders write once on release. It opens from Add
  Title, from Clip ▸ Title (`videos.clip.title`) and by tapping a title while it
  is open. On Android it uses the preview-mode host (no scrim, 45 % height), so
  the monitor stays usable for the inline field.

### Timeline

- **Scrolling.** A real horizontal scroll view with fixed track headers; the
  V2 bounded window and its "Showing …" line are gone. Content width is lead +
  duration × scale + tail (lead 24 pt/dp on both platforms, so at frame 0 the
  44 pt/48 dp playhead head and the first clip's 48 pt/dp In grip keep their
  whole hit region inside the scroll view; tail 72 pt on iOS, 76 dp on Android:
  the last Out grip's 24 and the "+" tile's whole hit region). Clips, ruler ticks,
  labels and waveforms are drawn only for the viewport plus one viewport each
  side, stepped by half a viewport. The view pages to keep a moving playhead in
  sight and keeps its leading frame across a width change (rotation, unfold,
  text size). Zoom and the leading frame live on the model (V4), so a mode
  change keeps them too.
- **Per-frame work (V4).** Track rows never read the playhead. Only small leaves
  redraw on a playback tick: the timecode, the playhead line and head, the
  ready band, and the paging follower. The selection is read once per redraw
  and passed to the rows. A ripple trim looks up the edited clip's end once per
  row, not once per clip.
- **Waveforms in segments (V4).** Peaks are read per clip in fixed segments from
  the clip's start, each at most 5 minutes of source and 1536 pt at the zoom
  bucket. The bucket is the clip's full width rounded down to a power of two.
  - A segment has about one peak per 3 pt: its points ÷ 3, clamped to 16…512.
  - Only segments that overlap the viewport are read. The model's
    `VideoWaveformCache` caches them per (clip, version, bucket, segment), so
    scrolling and culling never read again.
  - A clip longer than the engine's 10-minute read limit still gets its whole
    waveform.
  - Peak density can step slightly at a segment's end.
- **Toolbar** (`videos.timeline.toolbar`, 48 pt/dp with a hairline under it).
  It stays at the panel's top while the tracks scroll under it, except where
  the whole column scrolls (tabletop's short flat half, the large-text
  column). Leading: **+ Media** (`videos.timeline.addMedia`), an icon-and-label
  pill that is always there, filled ember on an empty timeline and raised with
  ember text once there are clips; it opens Media (the sheet on phones, the
  inspector's Media tab in wide). Wide and landscape add Split, Duplicate and
  Delete for the selected clip (`videos.timeline.split`, `.duplicate`,
  `.delete`; dim with nothing selected, while a form is open or Ask Senko holds
  the editor). Trailing: the **Ripple** toggle (per editor session, not saved),
  Zoom out, a zoom slider in wide (log scale over the same range, through the
  buttons' anchor rule), Zoom in and Fit. A row too narrow for all of it
  scrolls everything after "+ Media" sideways. The toolbar mirrors in
  right-to-left languages; the tracks under it do not. The timecode and the
  playback status are not here: they are in the viewer bar.
- **Zoom.** Buttons, the slider and pinch share one function (0.25…16× of the
  fitted width), anchored at the playhead, or the viewport's middle when the
  playhead is off screen.
- **Ruler.** 28 pt/dp at the default text size, with a baseline along its
  bottom edge; ticks stand on it and labels sit above them.
- **Track headers.** 56 pt/dp wide (growing with the text) with a type glyph
  (film; text for a video track holding only titles; waveform) and the short
  name V1, V2, A1. The short names are drawn verbatim in every language, as
  editors do.
- **Clip tiles.** Inset 4 in the lane, radius 7, the clip name on a small scrim
  chip at top leading; the whole lane height still takes taps. Video and image
  clips draw a **filmstrip** of their source frames (no effects, colour or
  fit): tiles `row height × sequence aspect` wide cut from the clip's start, so
  a scroll, move, ripple or trim keeps them in place; an image repeats its one
  frame. Until frames arrive, and where a frame can't be read (missing media),
  the tile is its flat colour; there is no spinner. Titles are a flat plum
  fill and sound an olive fill with the waveform tinted to match; these three
  content colours (`VideoClipColors`, tuned for light and dark) are the only
  new colours. A selected, moving or menu-target clip gets a 2 pt/dp ember
  outline and keeps its grips.
- **Filmstrip reads.** The adapter's host op `clipFrames` (action 17) returns
  small JPEG frames of a clip's source for a time range and caches decoded
  frames by media item. Hosts ask for at most 2 frames per call (it runs on the
  same worker as Play and edits, so a Play press waits behind two tile
  decodes at most) and read only the culled window, at a
  height bucket (48, 64 or 96, times the display scale, clamped to 24…160 px),
  cache tiles by their place in the media in a 48 MiB byte-bounded LRU that a
  memory warning empties, drop reads for a tile that scrolls away, keep the
  previous tiles through a failed read, and start no read while the preview is
  playing or preparing (a cached tile still shows). An edit elsewhere in the
  project reads nothing again.
- **Add media slot and "+" tile.** An empty project shows a dashed ember
  **Add media** slot on the first video lane from frame 0 (up to 320 wide,
  with "Photos, Files or a recording" where it fits;
  `videos.timeline.addSlot`); lanes and ruler are drawn even when empty. With
  clips, a small dashed **+** tile (`videos.timeline.addEnd`, a 44 pt/48 dp
  target) sits 26 pt/dp past the end of the first video track's last clip, so
  a selected clip's Out grip never covers it. It moves the playhead to the
  sequence end and, once that lands, opens Media, so the next pick is placed
  at the end. It scrolls with the content.
- **Playhead head.** Ember 14 × 18 with a 44 pt / 48 dp hit region; dragging
  it scrubs like the ruler. It carries the screen reader's adjustable element
  (one frame per swipe, through the same settle path as the frame steps); the
  ruler is hidden from screen readers.
- **Trim.** The selected clip shows 12 pt/dp ember grips whose 48 pt/dp column
  owns the drag (above any chip). The live edit snaps within 8 pt/dp to the
  playhead and other clips' edges (with a light haptic on iOS), then stops at
  one frame, at the media's head and tail (`mediaStart` / `mediaDuration` from
  the snapshot) and, for regular trims, at the neighbouring clips. With Ripple
  on, later clips follow. Release sends one `timeline.trim {clip, edge, mode,
  delta}`; the edit is drawn until the next revision. Screen readers trim one
  frame per swipe.
- **Move.** Hold a clip 0.35 s, then move it at least 8 pt/dp: the clip follows
  the finger with an ember outline and shadow, snapping by either edge; release
  sends one `timeline.move`. A pan that starts before the hold scrolls. A tap
  still selects at once.
- **Transitions.** Each transition is a chip across its cut (at least 24 pt/dp,
  hit region 44 pt / 48 dp, in the lower half of the row) showing its type's
  icon. At each cut of the selected clip that joins another clip and has no
  transition, a "+" chip sits just past the grip's column; it sends
  `sequence.applyVideoTransition {clip, edge}` and opens the new transition's
  panel. Chips touching a clip being trimmed or moved hide during the edit.
- **Transition panel** (`videos.panel.transition`, pseudo-command
  `videos.transition`, preview-mode host): a Duration slider in frames from 2 to
  min(60, the shorter neighbouring clip), disabled when that is under 3, writing
  one `sequence.setTransition {frames}` on release; Remove (error tint,
  `sequence.removeTransition`, closes the panel); and a type grid grouped by
  folder (each folder has its own translated name) and sorted by name. Changing
  the type re-applies `sequence.applyVideoTransition {clip, edge, effect,
  frames, reverse}` on the same cut. FilmCraft replaces the transition in one
  step, but the replacement has a new id and is re-centred on the cut, so the
  panel tracks its transition by cut (track, from clip, to clip), not by id. It
  closes itself when the cut has no transition any more (Remove, Undo).
- **Transition icons.** One icon per catalog id, distinct within its folder,
  from the shared `src/shared/videos/ui/transition-icons.json` (iOS SF Symbol and
  Android Material name per id, a fallback per folder and one overall). Rust,
  Swift and Kotlin tests check the table against the engine catalog, and Android
  rasterizes the glyphs so no two in a folder overlap by 80 % or more.

### Context bar and long-press menus

- **Context bar** (`videos.context`, actions `videos.context.<action>`), phones
  only (compact and tabletop): a 48 pt/dp row above the tool strip with the
  selected clip's name leading (semibold, up to 140 wide, truncated in the
  middle), then Split, Trim, Speed, Volume, Effects, Duplicate, Delete and Ask
  Senko, each an ember icon and label (Ask Senko last with the Senko mark, dim
  while unavailable). A bar too narrow for every action scrolls them sideways
  under the name, so on most phones Ask Senko starts off screen; the header and
  the clip menu still offer Ask. It shows while a clip is selected and hides
  while a form is open; its 48 pt/dp are always counted in the compact monitor
  height, so selecting a clip never moves the monitor. Speed, Volume and
  Effects open `clip.speedDuration`, `clip.audioGain` and `effects.apply` the way
  the tool strip opens forms; so does Trim (`timeline.trim`) on Android.
- **Trim row** (iOS, `videos.trim`): Trim changes the bar in place instead: Start |
  End, a frame earlier or later (held, they repeat; one Undo step a frame), the
  time trimmed since it opened, and Done. A step stops where the clip or a clip
  linked to it (its sound) has no more room. The playhead goes with the edge,
  after Undo and Redo too if it was on it. It is no form and locks nothing; exact
  numbers stay in the Trim form. A step still on its way trims the clip and edge
  it was made for, even if the row has changed or closed since; Undo, Ask Senko
  and Close wait for it. A Split of the clip ends the row, and so does its Undo
  or Redo.
- **Wide and landscape** have no context bar. Split, Duplicate and Delete are
  on the timeline toolbar; Speed (slider and Speed options), Volume, Trim,
  Effects and Ask Senko are rows in the Clip list (wide Properties, the
  landscape Clip sheet).
- **Menu** (`videos.menu.<action>`): Cut, Copy, Paste | Duplicate, Split |
  Delete | Ask Senko (V5, its own section, last), anchored to the clip tile
  (an iOS popover, an Android dropdown opened at the press point) or to the selected box on the preview (Android: at the
  press point). The tile shows the selected outline while its
  menu is open. Commands: Cut and Copy select the clip then `edit.cut` /
  `edit.copy`; Paste is `edit.paste` at the playhead and is disabled until a Cut
  or Copy succeeded in this session; Split selects then `sequence.addEdit`
  (only when the playhead is strictly inside the clip); Delete is `edit.clear`.
  **Duplicate** is `timeline.move {moves:[{clip, track, time: clip end}],
  copy:true, insert:true}`, one "Copy (Insert)" step that ripples later clips
  (FilmCraft's `edit.duplicate` duplicates a project-panel item, not a clip).
  Two-step actions run as one batch behind a pending guard, so each is one undo
  step; the header's Delete Video… uses `videos.menu.deleteVideo`.
- **Long press.** Hold 0.35 s and then move 8 pt/dp or more: a move (timeline)
  or a drag (preview), never a menu. Hold 0.35 s and lift with less than 8 pt/dp
  of movement: the menu. On the preview the hold must be still and on the
  selected box while paused; anywhere else it is a tap. Menus never open while a
  form is open, busy or recording. VoiceOver and TalkBack expose the same
  actions as custom actions on clip tiles and on the preview box.

## Playback

Senko plays the timeline with its own player. There is no AVPlayer or VideoView
and no proxy file. The engine's streaming player
(`src/shared/core/videos/src/player.rs`) renders composited frames ahead of the
playhead on worker threads, from a snapshot of the project, with titles,
transitions and effects. It renders at a long edge of 640 px. If, while it waits
(preparing or stalled), it stays below 0.9× real time for 2 s, it steps down to
480 and then 360 px. The paused frame
and export always render at full quality. Rendered frames go into one 128 MiB
cache for the whole process, keyed by FilmCraft's segment hashes, so after an
edit the unaffected ranges stay ready.

Audio is the clock. The platform output (AVAudioEngine on iOS, AudioTrack on
Android) pulls the mixed samples. A display link or Choreographer callback shows
the frame that is audible, after the output latency. Android's AudioTrack takes
samples in bursts, so the display extrapolates the output position between them
and still shows every frame. If no audio output is
available, a timer hands out the samples at the same speed. Any edit, scrub or
command that changes the picture stops playback, and the playhead commits where
playback stopped. Selecting a clip does not stop it.

Playback pauses on backgrounding, audio interruptions, a lost output device and
App Lock (iOS), and never resumes by itself. It never starts after open or
import. Picture in Picture, system full screen and AirPlay are not offered.

**Hardware decoding.** H.264 and HEVC sources decode with VideoToolbox on iOS
and MediaCodec on Android. Other codecs use FilmCraft's own decoders. A platform
decoder that fails mid-stream continues in software from the last keyframe, so
turning hardware decoding on never makes a file undecodable. Platform decoders
that run in software are declined because FilmCraft's decoder was faster in
measurements. This covers VideoToolbox on the iOS simulator and MediaCodec's
`c2.android.*`, `OMX.google.*` and `c2.goldfish.*` codecs, which is everything an
emulator has. More ▸ Advanced tools has a "Hardware decoding" switch, which is on
by default.

Hardware decoding is for playback only. Exports decode in software, so export
is unchanged by it. This covers engine export jobs and the native export loops
(iOS `VideosWorker.nativeExport`, Android `VideoNativeEncoder`). They render from
a media pool of their own, never playback's decoders or decoded frames. A player
running at the same time keeps its hardware decoders.

**Waiting.** Playback starts once 1 s of frames is ready ahead of the playhead.
While it waits:

- Play becomes an ember progress ring around a stop glyph, labelled "Cancel
  preview". Tapping it cancels.
- "Preparing preview…" shows under the timecode. VoiceOver and TalkBack announce
  "Preparing preview" and then "Playing".
- An ember band behind the ruler marks the frames that are ready to play. After
  a pause it shows what is cached.
- The rest of the editor stays usable.

A stall pauses on the current frame, shows the ring again and resumes by itself
once 1 s is ready.

**Speed gate.** A light project must start playing within 1 s of pressing Play
on the iPhone simulator and the Android emulator. The benchmark project is three
4 s H.264 1080p30 clips in a 1920×1080 30 fps sequence, with a title and two 1 s
cross dissolves. The gate requires `ttf_ms ≤ 1000`, no stalls and at least
24 fps delivered over the following 3 s. The benchmark is
`SenkoTests/VideosPlaybackBenchmarkTests` on iOS (run it with
`TEST_RUNNER_SENKO_VIDEOS_BENCH=1`) and the instrumented
`VideosPlaybackBenchmarkTest` on Android (instrumentation argument
`SENKO_VIDEOS_BENCH=1`). CI suites skip both. Real devices are spot-checked
only.

## History (V4)

The History list shows the engine's undo steps and jumps to any of them:

- **Where it lives:** the ⋯ menu's History item opens a sheet in compact,
  landscape and tabletop (`videos.menu.history`, sheet `videos.history`). In
  wide it is the inspector's History tab. Both use the shared kit's list
  (`EditorHistoryList` / `EditorHistorySheet`), the same one as Photos.
- **Rows:** row 0 is the base, "Opened" (`film` / `Outlined.Movie`). Then one row
  per step, oldest first. The current step has the ember fill and outline;
  undone steps stay listed, greyed, below it (value "Undone") until a new edit
  clears them. Tapping the current row does nothing.
- **Labels:** FilmCraft's label maps to the editor's own words through
  `src/shared/videos/ui/history-labels.json`, in sentence case and translated.
  Examples: Razor → Split, Clear → Delete. Five patterns (Apply, Edit, Add track
  effect, Import, New) name their argument. An effect argument is shown by its
  catalog name ("Apply Cross dissolve"). Anything unknown shows verbatim.
- **Session only, 50 steps:** the list is the editor session's undo history.
  It is not saved with the project, and reopening a project starts again at
  "Opened". The adapter keeps 50 steps; older ones are trimmed, and the base row
  is always index 0.
- **A jump is one revision:** the host-only op `historyJump {index}` (action 17)
  walks undo or redo as many times as needed, then saves once. Before it:
  - a drag in progress is cancelled and a scrub abandoned;
  - playback stops, and the playhead stays on the frame it reached;
  - a title being typed is written first, as a step of its own, and the jump is
    checked again after it. That step clears the redo rows, so a jump to one
    of them is dropped.
- **When jumps are refused:** while busy, recording or a clip action is on its
  way. Out-of-range rows are refused by the adapter.
- On a new project, a jump to "Opened" goes back before the sequence was
  created, as pressing Undo that many times would (FilmCraft's behaviour).
- Agent edits are listed with the same labels as manual ones. An Ask Senko
  request is one row, "Senko edit" (the engine's "Senko Edit"), with the ember
  Senko mark. The rows that get the mark are the top-level `senko` list in
  `history-labels.json` (`"senko": ["Senko Edit"]`), which iOS, Android
  (`VideoHistoryLabelTable.senko`, generated by `office_strings.py
  android-history`) and the Python checks read; the labels stay plain strings.
- An effect form's Apply is one row, "Edit <effect>" (V5): it sends one
  `batch` of `effects.setParam` commands, so one Undo restores every parameter.
  Adding the effect is "Apply <effect>", so the two rows read differently.

## Ask Senko (V5)

V5 of the suite UI design (Ask Senko).
This section records what was built on both platforms. Ids and icons are in
[icons and ids](videos-ios/icons.md#ask-senko-v5).

### Entry points

- **Header:** the Senko mark (`videos.ask`) on phones, or the "Ask Senko" pill
  on bars 600 pt/dp and wider (see [Chrome](#chrome-v2)). It opens the panel
  with the scope the selection gives. It is enabled while a project is open and
  nothing is recording. It stays on while a request runs, because it only shows
  the panel.
- **Context bar** (phones): the last chip, `videos.context.askSenko`. It opens
  the panel about the selected clip. A title being typed is written first.
  Where the actions don't fit, the bar scrolls and the chip starts off screen
  (see [Context bar](#context-bar-and-long-press-menus)).
- **Clip list** (wide Properties, the Clip sheet): the Ask Senko row,
  `videos.clip.askSenko`, about the selected clip, as the chip.
- **Clip menu:** the last row, `videos.menu.askSenko`, in its own section, on a
  clip tile or on the preview's selected box. From the preview's menu the scope
  is the selected title when it belongs to that clip; otherwise it is the clip.
  The menu closes first and the panel opens 0.35 s later, so the prompt then
  takes the keyboard. Done, Back and the editor going away cancel that delayed
  open. VoiceOver and TalkBack list Ask Senko among the clip's actions.
- An entry point tapped while the panel already shows focuses the prompt again
  (`focusRequest`).

### The panel

Ask Senko is the shared `EditorChatPanel` (iOS `Views/EditorKit`, Android
`ui/editor/panel`) on the normal chat engine, with the id prefix `videos.ask`.
`VideosEditorHost` (iOS `Videos/Ask`, Android `videos/ask`) is the project's
`ChatEditorHost`: it offers the `senko_videos` tool, the prompt section and the
per-request note, and runs each call on the open project. Each project keeps its
history in its own chat, which also shows in the main chat list with the Videos
icon; tapping that row reopens the project with the panel at half.

- **Header:** the model, the size toggle and Close, from the panel.
- **Context line and chip** (`videos.ask.context`, `videos.ask.chip`): what the
  request is about, with the mark and a ✕ (`videos.ask.chip.remove`). The line
  reads "Project · Whole sequence · 00:00:00:12" with no chip, or "Project ·
  00:00:00:12" with one. The chip reads "Title · Hello", "Clip · beach.mov",
  "Clip · beach.mov +2" for several clips (a clip and its linked audio count as
  one) or "In–Out · 0:01–0:03". It follows the selection while the panel is
  open. The ✕ makes the request about the whole sequence, deselects nothing,
  and stays until the selection changes. The chip can't change while a request
  runs.
- **Transcript:** the question, Senko's reply and the status, as in any chat.
  A model that isn't set up shows "Set up a model in Settings to use Ask Senko."
  with Open AI Settings (`videos.ask.settings`).
- **After a change:** "Updated by Senko" (`videos.ask.updated`), then one of
  these:
  - Undo (`videos.ask.undo`). It takes the whole message back.
  - "Changes undone".
  - "The video changed since, so Undo is off." (`videos.ask.undoOff`).
- **Composer:** the chat composer (`videos.ask.field`, Send and Stop).
- **Close** (`videos.ask.close`) stops a running request; what already changed
  is still folded into one step on the way out.

### Placement (ruling 6)

Videos uses the shared placement; there is no card in the monitor column.

- **Phones** (compact, tabletop and landscape): a sheet over the context bar and
  the tool strip (landscape has neither: the sheet sits at the workspace's
  foot). Both stay in the layout (hidden, not hit) so nothing moves.
  The sheet's detents come from the panel; with the keyboard up it rides above
  the keyboard. In landscape the monitor column leaves the workspace's foot free
  for the collapsed sheet, and the monitor gives up that height.
- **Tablets, folds and the Duo:** a side panel beside the editor; on an Android
  hinge it takes the pane opposite reading start. On the Duo outer screen the
  panel is a sheet and its actions share the side rail with the editor's.
- **Short windows** (under 480 pt/dp): the panel's compact rule, so the
  transcript keeps its own room and the composer stays one row.
- **The timeline stays live:** the ruler, the playhead head and the viewer
  bar's timecode stay usable while the panel shows.
- **Layout changes:** the panel survives fold, unfold and wide ↔ compact. The
  draft, the chip and the request live on the model.

### How a request runs

- **Scope (ruling 2):** the scope is a prompt hint, not a limit the engine
  enforces. With the chip on, the scope is the selected title layer, else the
  selected clips, else the in/out range, else the whole sequence. Removing the
  chip makes it the whole sequence. Commands that work on the selection do
  follow it: each batch starts with only the scope's clips selected (nothing
  for a range or the whole sequence), and the user's own selection comes back
  afterwards unless Senko selected something else.
- **Model and tool:** the chat's model, run through `VideosEditorHost` (see
  *Engine owner and routing* below), with the system prompt, first message
  and tool from `src/shared/videos/agent-prompts.json` (`ask-cases.json` pins
  the outputs on both platforms). The one tool, `senko_videos`, has four
  actions:
  - `outline`: the project, its media (also what isn't on the timeline), the
    markers, the tracks and the clips;
  - `inspect {clip}` or `inspect {effect}`: a clip's current settings, or an
    effect's parameters with their ranges;
  - `commands {filter?}`: the usable commands and their fields; a list too long
    for fields gives every name instead;
  - `edit {commands}`: 1–100 `{id, params}`. Times are `{"frame":48}` or
    `{"seconds":2}`. The engine refuses a bare number shorter than a frame and
    a parameter the command doesn't have, and says which ones it has.

  A request has at most 8 turns. Reads are capped at 24,000 UTF-16 units; a long
  output is cut with a note, never dropped silently.
- **What Senko may run:** the editor's supported commands, minus `file.`,
  `senko.`, `history.`, `project.`, `record.`, `multicam.`, `edit.undo`,
  `edit.redo` and `edit.purge`. The app refuses these before the engine sees
  them, and the adapter's `batch` refuses `senko.*`, `history.*`, `edit.undo`
  and `edit.redo` again. There is no generative media and no server change.
  The chat agent's `senko-videos` contract (`docs/VIDEOS_AGENT.md`) is
  unchanged, but its writes to the open project now go through the host and the
  editor lock (see [Engine owner and routing](#how-a-request-runs)).
- **One tool call, one batch (ruling 3):** each `edit` is one adapter `batch`,
  sent at the revision Senko last read. A failed batch puts the project back,
  and its error goes to the model (`edit_failed`); nothing is half-applied. A
  stale revision is refused (`stale_revision`): Senko reads again and may retry
  once, and a second refusal tells it to stop.
- **One request, one step:** right before the first change, Senko sends
  `historyMark`. On every way out (done, Stop, Close, Done, Back, an error, the
  limit, the background) it sends `historySquash "Senko Edit"`, which folds its
  steps into one History row. If nothing was pushed, it sends `historyUnmark`
  instead, and History is as it was.
- **Another writer (ruling 1):** Senko compares History's fingerprint
  `(history.serial, past.last, past.count, redo.count)`. It doesn't use the
  revision, because selection and playhead moves bump it. `serial` catches a
  push (`past.count` stops growing at the 50-step limit); the counts catch an
  undo, a redo or a jump, which never move `serial` and can leave another
  "Senko Edit" on top (the request before). After Senko's batch the expected
  History is one more serial, Senko's label, no redo, and one more step (or the
  same count once the limit trims). A background job's step (mask tracking,
  scene detection) counts in `serial` too, when the adapter's `poll_jobs` saves
  it, so it reads as an earlier step, not as another writer.
  - The first foreign step seen after one of Senko's own ends the request
    (Stopped).
  - Senko's steps then stay separate, nothing is squashed, and the panel's Undo
    is off ("The video changed since…").
  - If Senko had no step yet, the mark is dropped and the model may retry.
  - A squash the adapter refuses (the mark was trimmed out at the limit) also
    leaves the steps separate, with Undo off.
- **The panel's Undo:** one `edit.undo`, sent only while History still shows
  the squashed step's fingerprint, counts included: after two requests, an undo
  or a jump below the second one turns the panel's Undo off ("The video changed
  since…"), so it never takes back the first. An undo followed by a redo is the
  same History again, so Undo comes back. History is read first, and the undo goes out
  at that read's revision, so a step that landed unseen refuses it. A title
  being typed is written instead, and Undo then turns off.
- **Engine owner and routing:** Ask has two write paths, both through
  `VideosEditorHost`.
  - The panel's `edit` runs through the worker (actions 5 and 17) on the
    editor's own engine owner and revision.
  - A `senko-videos` write (`run`) to the open project, from this chat, is routed
    to the host (iOS `agentRun`, Android `agent`). It runs the engine's agent
    (action 16) through the editor's `askStep`, so it takes the editor lock and
    the History mark like an `edit`, counts as Senko's own step, joins the
    message's one Undo and parks playback. A `run` on a project the host holds
    that isn't routed (another chat's) is refused as busy, as the lock refuses
    the person.
  - A routed write doesn't raise "Updated by Senko": on iOS it posts no
    `.senkoVideosChanged`; on Android it still calls `VideoUpdates.changed()`,
    but the held editor already shows the write and the refresh waits for the
    release and finds nothing new. An unrouted agent write (no message open)
    posts as before and shows the banner. An Ask step ends a banner run.
- **Busy:** Send while other work holds the editor, or a request that can't
  take the editor, shows "Videos is busy. Try again in a moment." as the panel's
  error; the prompt stays for the retry.
- **Consent:** iOS asks for `AIDataSharingConsent` inside the runner. If it is
  declined, the panel shows the consent text as an error. Android has no gate,
  matching Slides and Photos.

### The editor while Senko works

- Before Ask takes the editor, a title being typed is written, forms close,
  playback pauses and a preview gesture is dropped. This happens only when the
  request can take the editor.
- While Ask holds the editor, these are refused:
  - the person's edits, and the editing keys;
  - header Undo and Redo, and History jumps;
  - forms, preview gestures, and the clip gestures (trim, move, selection,
    transition chips, Add media).

  Title edits typed meanwhile are refused, not queued.
- **The transport stays usable:** the ruler scrubs, the playhead moves, and Play
  plays. A Senko step that changes the picture stops playback and parks the
  playhead where playback reached; the monitor shows that frame.
- **Done and Back** stop a running request. The request settles, the steps
  fold, and the editor closes (Done) or the panel closes (Android Back with the
  panel open). On Android, Back is never swallowed while Ask holds the editor.

### Banner Undo for an agent run

This is the V2 deferral, ruling 5. The banner counts the chat agent's
consecutive steps since it appeared:

- Each sync adds `serial` pushes. A selection or playhead move carries the run
  forward.
- An own edit, an undo, a History jump or an Ask step changes the revision,
  dismisses the banner and ends the run. So the banner's Undo never takes back
  anyone else's step.

Its Undo jumps (`historyJump`, one revision and one save) to the step before
the run's first step. It does this only when all of these hold:

- the run is clean (no agent undo or jump inside it);
- it has at least 2 steps;
- `serial` and `past` are where the run left them (capped at 50);
- History's older rows still line up.

Otherwise it sends one `edit.undo`, as before. That covers another writer in
between, a run whose first step fell off the 50-step History, and rows at the
cap that don't line up. A jump that History would refuse (busy, a clip action
on its way) leaves the banner and its Undo in place. Header Undo and ⌘Z stay
one step.

### Effect Apply as one step

This is the V2 deferral, ruling 4. An effect form's Apply sends the changed
parameters as one `batch` of `effects.setParam` commands (in paramInfo order;
keyframes only for animatable parameters, at the playhead). The batch is
labelled "Edit <engine effect name>" (FilmCraft's own label for one
`effects.setParam`), and History translates the label through the `"Edit "`
pattern; adding the effect stays "Apply <effect>". One changed parameter is still a batch, so it keeps the
label. No changes send nothing and close the form. A failure applies nothing,
and the form stays open with the error.

### Known limits

- On phones the context bar scrolls when its actions don't fit, and Ask Senko,
  the last chip, starts off screen with no overflow cue. The header and the
  menu reach Ask in one tap.
- The inspector's History tab label is partly clipped ("Verlauf" in German) on
  the debug wide seam of a folded Duo or a 411 dp phone. There is no iPad pass
  on the iOS 27.1 runtime, so wide is checked through the seam only.
- Android's context line can break after "·".
- If Senko's edits cancel out, no "Senko edit" row is left: a batch that cancels
  out pushes nothing, and a squash over steps that cancel out drops them (one
  revision, `squashed:false`).
- A playhead-only batch doesn't stop playback.
- Banner Undo at the History cap uses labels as row identity. An undone step
  put back under the same label, over rows that all share that label, still
  looks like a trim. The 50-step limit is a client constant on both platforms,
  so it must follow the engine's limit.
- On iOS, a close that waits more than 10 s for the request to settle gives up
  silently. On Android it shows as Failed.

## Keyboard (V4)

The full table and the per-platform wiring are in
[shortcuts](videos-ios/shortcuts.md); `src/shared/videos/ui/shortcuts.json`
is the source of truth. The calls made for V4:

- **J and L:** the player has no shuttle (no reverse playback or variable
  speed). So J pauses and steps one frame back, repeating while held, and L
  plays forward at 1×. K pauses.
- **I and O:** these are FilmCraft's `markers.markIn` / `markOut` on the program,
  so each is one undo step and a History row ("Mark in", "Mark out"). ⌥X clears
  both as one step. The ruler shows ember flags at the in and out points, with a
  12 % ember band between them.
- **S and ⌘B:** the tool strip's Split, with the same semantics: `sequence.addEdit`
  on the selected clip at the playhead, and nothing with no clip selected.
- **⌘ on Android is Ctrl only.** Meta chords pass through to the system (Meta+/
  lists the shortcuts), as Photos does.
- **Keys never act while a text field has them.** That covers the inline title
  and any form field. The editing keys (Split, I, O, ⌥X, Delete) do nothing while
  busy, recording or a form is open; playback, step and zoom keys still work.
- **Sheets pause the keys.** On Android this includes the compact Editing tools
  sheet; in wide and landscape the tools are inline and keep the keys.
- **One key, one step:** each key sends one engine command, so it is at most one
  undo step. A title still being typed is written first, as a step of its own.

## State and accessibility

Importing, saving and exporting have distinct progress and cancellation states.
An edit failure retains the previous project and selection. A saving error keeps
the editor open and offers retry or Save a Copy. Do not dismiss into a library
that implies unsaved work was saved.

Large text reflows controls into fewer columns. Screen readers can select clips,
read track/name/start/duration, navigate by frame and trim without dragging.
Selected state has a shape/label as well as colour. Reduced motion disables
decorative transitions. Avoid automatic playback after open/import. Pause on
backgrounding and audio interruptions; resume only after an explicit action.

## Assistant edits

The assistant names the same project and current revision as the editor.
Permission-gated edits go through the shared serial coordinator. Show the result
in the timeline and retain Undo. An export reports a real file only when encoding
finishes successfully. Multiple windows either share that owner or acquire an
explicit exclusive lease; they never write competing project snapshots.

## UI acceptance

Validate iPhone, iPad, compact and expanded Android layouts, separating hinges,
large text, screen readers, dark appearance and keyboard/picker transitions.
Run a real sequence: import phone footage, trim, split, change audio gain, add a
title, undo/redo, save/reopen and export. Compare the decoded result to the
selected timeline range and inspect both audio and video. The new UI must operate
on real FilmCraft project state, not independent native mock clips.

## Delivered baseline and remaining interface work

The current UI reuses Senko tokens and adds Home → Videos, an on-device library,
named landscape/portrait/square 1080p projects with 24/30/60 fps choices,
Photos/Files media import, preview/frame
stepping, a scrollable multitrack timeline and clip selection. It provides
colour clips and titles, trim/move/split/delete, undo/redo, typed editing forms,
effect/colour parameters and keyframes, audio gain and export/share/cancellation.
Both platforms provide clip dragging (hold 0.35 s first), fit-to-frame
and timeline zoom through buttons, a slider (wide) or pinch. Wide layouts place media, monitor and inspector
side by side. Playback streams from Senko's own player (see Playback above).

Editing forms retain numeric labels, validate whole numbers, finite values and
hex colours before Apply, and preserve invalid input for correction. Colour
matte creation starts with the ember token `#AF451F` and five seconds. iOS also offers the
system colour picker. Nested parameter defaults remain attached to their child
fields rather than making the parent object optional.

Move and Trim use dedicated selected-clip inspectors. Move presents named,
unlocked tracks of the same type, exact start frames, a playhead shortcut,
overwrite/insert placement, copy and linked-clip options. Trim provides Start/End,
Regular/Ripple and signed frame changes with one-frame shortcuts. Numeric
shortcuts update the visible field as well as the submitted value.

Projects can be shared as a ZIP containing their media and imported from Files
into a new project. The shared importer validates paths, sizes and project state
before opening the copy. Long timelines scroll through the whole sequence at any
zoom (see [Timeline](#timeline)).

The library shows versioned thumbnails and durations. Managed transfers show
progress and cancellation; missing media can be relinked without losing edits.
Timeline clips display decoded waveforms, read in segments for the visible range,
and video clips a filmstrip of their source frames (see [Timeline](#timeline)). Dedicated
tools expose color scopes, interpolated keyframe graphs, camera-angle grids and
cuts, mask tracking, voice-over and on-device transcription, timeline interchange,
and optional accelerated rendering/HDR delivery. Assistant access shares the
same serial engine owner and project revision.

The UI polish follows the Docs editor's compact native toolbar and grouped menus.
Import/create actions live together in Add media; clip actions are grouped by
purpose; More opens editing tools, the mixer and history; exports have their own
menu. Advanced controls use navigation rows, and the full command catalogue is
searchable. Shared Senko surfaces, readable labels, 48-point targets and a full
selection outline keep the editor coherent in light and dark appearance.

The supported command browser is a structured form interface, not a claim of full
desktop feature parity. See the [adapter README](../../src/shared/core/videos/README.md)
for build, capability and runtime limits.
