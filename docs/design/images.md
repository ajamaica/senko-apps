# Senko Photos: editor layout and Adjust

This describes the Photos editor (code name Images) as it ships on iOS and Android after the editor polish. Both
platforms build the same layout from the same rules; where they differ, this says so. The editor reads as a document on
a pasteboard, with adjustments under the thumb and panels that always hold something useful.

Shared values live beside the Images code in `src/shared/images/ui/`: `canvas-colors.json` (pasteboard and
checkerboard), `history-labels.json` (History names, including "Adjust") and `command-icons.json` (list icons). Each
platform keeps them as constants, with a unit test that the constants equal the JSON.

Chrome uses `SenkoDesign` roles on iOS and `SenkoTheme` (Material colour) roles on Android. The pasteboard and the
two checkerboard tones are the only colours that are not roles. iOS has no radius tokens, so the radii below are
literals on both platforms.

## Canvas

- The canvas area is the **pasteboard**, darker than the panels in both appearances. Its light and dark values, and
  the checkerboard's, are in `src/shared/images/ui/canvas-colors.json`.
- The document has a 1 px edge (`line` on iOS, `outline` on Android) and a soft shadow (black 35 %, radius 12, y 4).
  Both sit outside the document's pixels, follow pan and zoom, and are clipped to the viewport plus 40, so a document
  zoomed far in never makes a large shadow layer.
- Transparent areas show one **checkerboard**: a `checkerA` ground with `checkerB` squares where row + column is
  even. Squares are 8 pt/dp on screen at every zoom, anchored to the document's top-left corner, drawn only where the
  document is in view. Layer thumbnails use the same pair at 4.
- Zoom limits are unchanged: 0.25 to 16, where 1 is Fit. A double tap toggles Fit as before.

### The blank slot

A new, empty image shows one dashed ember slot centred on the document: a plus, **Add a photo**, and **From Photos
or Files, or start drawing** where it fits.

- **Blank** means one layer, nothing to undo or redo, and a uniform picture. Uniform is checked on a 16 × 16 grid of
  samples at `x = i·w/16`, `y = j·h/16`; two fully transparent samples count as equal whatever their colour. The
  picture rule keeps an opened photo (one layer, empty History) from showing the slot. A flat-colour image opened from
  a file shows the slot until its first edit.
- The slot goes with the first edit. It comes back only when History is empty again and the picture is uniform.
- It is `min(300, document width − 24)` wide, centred on the document on screen. It is not drawn when the document
  on screen is narrower than 144 or lower than 96, and drops its second line under 220 wide or 140 high.
- It takes a **single tap** only, which opens the Add menu. Pinch, pan, double tap and long press that start on it
  behave as on the bare canvas. With a canvas tool open (Move, Select, Crop, Brush, Eraser, Text, Paths) it is drawn
  but takes no touches, so a stroke that starts on it draws.
- VoiceOver and TalkBack read it as the button "Add a photo", which opens the menu whatever tool is open.
- It hides while a command form's preview is on the canvas.

## The bar under the canvas

The canvas and a bar below it are one panel: radius 12, inset 8, a hairline between canvas and bar. The floating bar
at the canvas's foot keeps only the open tool's options and is not shown when the tool has none. Zoom moved from it
to the bar under the canvas.

### Phone, landscape and tabletop

One 48 pt/dp row:

- **+ Add**, an icon-and-label pill (32 high in a 44 pt / 48 dp target). Filled ember while the image is blank (the
  slot's rule), tinted afterwards. It opens the Add menu.
- **Layer chip**: the selected layer's 24 pt thumbnail, its name and a chevron. It opens Layers. Its spoken label is
  the layer's name, or "Layers" with no layer selected.
- **Percentage**: zoom as a percentage of actual pixels. A tap toggles Fit and 100 % (100 % when fitted, otherwise
  Fit). Touch and hold opens Fit, 50 %, 100 % and 200 %, then Zoom in and Zoom out.
- **Fit**: icon only, spoken "Fit to screen".

The name drops under 340 wide. At accessibility text sizes (Android: font scale above 1.3) the bar stacks into two
rows: Add and the chip without its name, then the percentage and Fit. Every target stays 44 pt / 48 dp.

On a phone in portrait the bar is **hidden while Layers is open**. The chip that opens Layers would be redundant, Add
is the panel's own **+**, and zoom stays on gestures. The canvas takes the bar's room. On iOS the canvas panel keeps
its 8 pt inset below the canvas while Layers is open, so the canvas is still a rounded card above the panel.

### Wide

The bar shows the selected layer's thumbnail and name leading (not a button: Layers is always open), and trailing
zoom out, a zoom slider (log scale, 25 % to 1600 %), zoom in, the percentage and Fit. It drops the slider under 420
wide and the steps under 280, keeping the steps in the percentage's menu. There is no Add pill in wide; Properties and
Layers hold Add. The wide header keeps its zoom text ("· 38%") beside the size.

### Floating tool bar

The band it needs (68 pt on iOS, 72 dp on Android) is reserved only while it shows. When it appears or goes, a fitted
canvas refits and any other zoom keeps its real scale.

## The Add menu

One definition, used by the bar's Add pill, the Layers panel's **+**, the blank slot and the no-tool tiles. In order,
each with an icon:

- Image ▸ from Photos, from Files
- Empty layer
- Text (enters the Text tool)
- Adjustment ▸ (the adjustment layer kinds)
- Group

Items are disabled while the editor is busy.

## Properties with no tool

Wide Properties with no tool open, and the tabletop flat half with no tool open, show two groups instead of a hint
sentence. The flat half scrolls the groups above the tool strip, with the usual fade. The phone shows nothing here.

- **Add**: four icon-and-label tiles in a 2 × 2 grid: Photos, Files, Layer (an empty layer) and Text. They run the Add
  menu's actions.
- **Image**: one group of rows.
  - **Size**: "W × H px". iOS groups the digits as its header does ("4,000 × 3,000 px"); Android does not. Not a
    button.
  - **Layers**: the count of layers, nested ones included (a group and its two children count 3). Not a button.
  - **Image Size…**: opens the existing Image Size form. The only button, with an icon and a chevron.

The wide Properties title stays "Image tools".

## Adjust

The Adjust tool's first screen is inline dials and looks. **All adjustments** opens the full list of adjustment
commands and their forms, unchanged; Invert is in that list.

### Dials

Each dial drives one parameter of one existing command; the command's other parameters stay at engine defaults.

| Dial | Command · parameter | Range | Step |
|---|---|---|---|
| Exposure | `image.adjustments.exposure` · exposure | −3 to +3 | 0.05 |
| Brightness | `image.adjustments.brightnessContrast` · brightness | −150 to +150 | 1 |
| Contrast | `image.adjustments.brightnessContrast` · contrast | −50 to +100 | 1 |
| Saturation | `image.adjustments.hueSaturation` · saturation | −100 to +100 | 1 |
| Vibrance | `image.adjustments.vibrance` · vibrance | −100 to +100 | 1 |
| Sharpen | `filter.sharpen.unsharpMask` · amount | 0 to 200 | 1 |

- Exposure is narrower than its command (±20) and Sharpen than its unbounded amount; the others use the command's
  range. Contrast's range is not centred, so its knob sits left of the middle at 0.
- Values are clamped and rounded to the step, never a negative zero; a value that rounds to 0 is neutral.
- Sharpen is one-sided: no centre mark and no sign, and 0 means no step (unsharp mask has no neutral amount).
- Value text shows a sign except at 0 ("0"), with U+2212 for minus; Exposure has one decimal, the rest are whole.
  VoiceOver, TalkBack and the arrow keys move a dial by its step (Exposure by 0.1).

### Looks

None, Warm, Cool and Mono. One look at a time; None clears it.

- Warm: `image.adjustments.photoFilter` with `warming85` at density 25.
- Cool: `image.adjustments.photoFilter` with `cooling80` at density 25.
- Mono: `image.adjustments.blackWhite` with engine defaults.

Warmth on the boards is covered by Warm and Cool. Shadows stays in All adjustments (Shadows/Highlights). **All
effects** beside the looks opens the Effects tool.

### Session

Dial values and the look are **pending** while Adjust is open. They go to the staged preview together: the look
first, then the dials in table order, skipping neutral ones. Brightness and Contrast share one step, sent with both
values when either is set.

- Dragging a dial updates the picture through the staged preview's throttle: one render in flight, the newest request
  wins. Above 12 MP (12,000,000 pixels) the picture changes only on release. A command form instead renders 200 ms
  after its slider stops, so a dial drag updates the picture more often than a form's slider does.
- **Done** (phone) or **Apply** (wide) commits every pending step as one undo step named **Adjust** in History, and
  returns the dials to neutral. With nothing pending they are disabled.
- **Reset** returns everything to neutral without committing.
- Leaving Adjust commits first, as Done does: another tool, closing the tool, the layer chip, selecting another layer
  (the values land on the layer they were set on), closing the editor, Share or export, and Ask Senko starting.
  Other edits commit first too: adding an image, a stroke, any command or operation.
- **Undo** while values are pending acts as Reset and leaves History alone. **Redo** and History jumps wait until
  nothing is pending. Undo or Redo pressed while a commit is landing waits for it, then acts on it.
- A commit runs exactly once however many exits race it. If it fails (the image changed underneath), the values come
  back as pending and the editor says why. If the editor stays busy past 10 seconds (Ask Senko holding the image), the
  values stay pending and the editor says "Images is still working. Try again in a moment."
- **Outside changes** (an agent write, a sync): when the editor is idle, the pending values are committed on top of the
  change. A change that has already landed cannot be preceded by a commit, so the adjustment applies to the new pixels.
  If the change removed the layer, made it inactive or made it ineligible, the values are dropped. When the change
  arrives while the editor is busy, the values stay pending, are shown on the new pixels and are committed at the next
  exit; the editor cannot tell an outside write from its own work landing while busy.
- **Autosave** saves committed state only and never commits pending values.
- **Going to the background** commits nothing. A Duo fold backgrounds the app, and a fold must not commit. The values
  stay pending in the editor; if the app is killed in the background, the uncommitted values are lost.
- A layout change (fold, unfold, rotation) keeps the values, the active dial and the open page.
- A dial drag holds autosave like a canvas gesture. If the values change from outside mid-drag, the drag ends and the
  dial follows the editor.

### Eligibility

The dials and looks work only on an **unlocked pixel layer**. For text, shape, group, adjustment and fill layers,
Smart Objects, locked pixels (Lock All or Lock Pixels) or no selection, the panel shows only "Select a photo or pixel
layer to adjust it." and All adjustments; Reset and Done are not shown. Smart Objects are blocked although the engine
would record a smart filter; they go through All adjustments. As the commands do, an adjustment applies only inside an
active selection.

### Look tiles

Each tile is the selected layer with that look applied, read at 192 px through the layer preview (action 25). None is
the plain layer thumbnail. Tiles are read one at a time, keyed by layer, canvas and committed revision, when Adjust
opens and when the layer's pixels change. No tile is read during a canvas gesture or a dial drag; the reads catch up
afterwards. Pending dial values never ask for tiles. Until a tile arrives it shows the plain thumbnail. A failed read
is not retried until the key changes. Tiles show the whole layer even when a selection limits the adjustment.

### Layout

- **Wide**: the section header holds Reset and Apply. One 44 pt (Android 48 dp) row per dial: label, a slim slider
  with a centre mark for two-sided dials, and the value in a chip. Then **Looks** with All effects at its right, the
  four 64 × 64 tiles, and the All adjustments row.
- **Phone and landscape**: the header holds Adjust, a **Looks** toggle, Reset and Done. The panel shows one page at a
  time, both pages the same height so the canvas never moves:
  - **Dials** (default): a sideways-scrolling row of 44 pt rings in cells at least 56 wide (the value inside, the
    label beneath; a set dial gets a tinted ring, the active one ember), ending in an All adjustments cell. Under it,
    one 48 pt ruler for the active dial, with a centre mark for two-sided dials.
  - **Looks**: the four tiles and an All effects tile. Choosing a look stays on this page.
  The Adjust panel uses the same phone share as other tools, and the canvas keeps at least 240 pt/dp at default text
  size.
- **Tabletop**: the looks row sits above the dials when the flat half has room for both; otherwise it waits behind the
  Looks toggle.
- **Large text**: header buttons and dial labels stop growing at the largest standard size (iOS: xxLarge, with the
  large content viewer; Android: 1.3 × font scale). The header falls back to two rows, then one action per line.
  Targets stay 44 pt / 48 dp.
- A system slider stands in for each drawn slider for VoiceOver and UI tests on iOS. On Android each dial and slider
  carries its label, its value text and a progress range.

## Lists: Effects, All adjustments and More

Rows share one style on both platforms: a 24 pt/dp category icon, the title, a secondary reason when a command
cannot run, an optional detail and an optional chevron, at least 44 pt / 48 dp high. Disabled rows are dimmed to 45 %.
The same row is used by the no-tool Image group and the All adjustments entry.

- The icon comes from `command-icons.json`, keyed by the full menu path ("Filter › Blur"); a path not in the table
  falls back by command family (filter, adjustment, other).
- Lists are grouped under section headings. Commands the engine can never run (invalid or unsupported input, or an
  automation-only command) are not listed on either platform. Forms are unchanged.

## Wide tool column

60 pt/dp wide, with 52 pt/dp tiles (icon over a two-line caption). The active tile is raised with an ember tint. The
foreground and background colour pair stays at its foot, refitted to 60.

## Smaller changes

- Android Channels, Select and the All adjustments page use full-width icon-and-label actions, as iOS does.
- The Android layer lock is a 48 dp target with a spoken label; the Android tool strip uses the same surface role as
  iOS.
- The iOS Layers toolbar's delete uses the destructive role, not a literal red.

## Start sizes, painting and export

- **New text** starts at a twelfth of the image's short side, never under 48 pt, and is centred on the image. The
  size is in points, which the engine draws as resolution ÷ 72 pixels, so a 300 dpi file gets fewer points for the
  same height. The Size slider reaches half the short side (at least 300 pt). On iOS the keyboard's bar carries
  Apply, since the keyboard covers the panel's own.
- **The brush** starts at a fortieth of the image's short side, between 24 and 500 px.
- **A paint stroke on a layer with no pixels to paint** (an added photo, text, a shape) lands on a new layer above
  it, as one History step with the stroke. A pixel layer, a layer with a mask and a channel take the paint
  themselves. The eraser is not redirected: it says "Select a pixel layer to erase."
- **After a crop** the view goes back to Fit, and the ratio that was picked stays picked for the next crop. Opening
  the tool, ✕ and a revision from elsewhere go back to Free.
- **Crop ratios**: Free, Original, 1:1, 4:3, 3:2, 16:9, then the portrait 3:4, 2:3 and 9:16.
- **Export** lists every format, PNG first; Share sends PNG. A note after an export is shown only when it is news:
  a flat format merging the layers, and JPG or WEBP compressing, are not.
- **The exported file** is named after the image on both platforms.
- **An imported picture** takes its file's name; one from the iOS Photos picker, which gives none, is "Photo". A name
  the library already has is numbered: "Photo 2", "Photo 3".
- **The app is called Photos** in the Production tab, its library title, its alerts and its messages. Ids, folders and
  the tool's row in Permissions keep "images" ("Photos" there is the device's photo library).

## Engine adapter

Two additions in Senko's adapter (`src/shared/core/images`); PhotoCraft itself is unchanged.

- **Action 25, layer preview**: `{layer, size, steps}` gives an RGBA thumbnail of one layer, at most 256 px, with up
  to 16 steps applied to the small copy. Steps must be `image.adjustments.*` or `filter.*`. The read builds the
  layer's thumbnail into a throwaway document and runs the steps there; it changes no document state and ignores the
  live selection.
- **Action 26, labelled commit**: `{label, steps}` at a revision runs 1 to 100 steps as one undo step with the given
  History label (1 to 64 bytes, no control characters, not "Senko Edit"). It runs the same command checks as a plain
  run (the file-path policy included) and settles the Ask Senko mark as a plain run does; unlike the agent's
  multi-command edit it has no fixed "Senko Edit" label and no native-save validation. It fails as a whole and leaves
  nothing behind when any step fails, or as stale when the revision moved.

## Ids and test tags

The same ids on iOS (accessibility identifiers) and Android (test tags). Existing ids kept their names when their
controls moved; the zoom ids now sit in the bar under the canvas.

- Canvas: `images.canvas.addSlot`; Android's panel `images.canvas.panel`.
- Bar: `images.bar`, `images.bar.add`, `images.bar.layer`, `images.canvas.tool.zoom` (the percentage),
  `images.zoom.fit`, `images.zoom.menu.fit`, `images.zoom.50`, `images.zoom.100`, `images.zoom.200`,
  `images.zoom.in`, `images.zoom.out`, `images.zoom.slider`.
- Properties with no tool: `images.inspector.none`; tiles `images.properties.add.photos`, `.files`, `.layer`, `.text`
  (the Add menu's own items keep `images.add.*`); rows `images.image.size`, `images.image.layers`,
  `images.image.resize`.
- Adjust: `images.adjust.dial.<dial>`, `images.adjust.slider`, `images.adjust.look.<none|warm|cool|mono>`,
  `images.adjust.looks` (the phone toggle), `images.adjust.dials`, `images.adjust.looks.row`, `images.adjust.reset`,
  `images.adjust.done` (Done and Apply), `images.adjust.all`, `images.adjust.allEffects`, `images.adjust.back`,
  `images.adjust.ineligible`.
- Android only: `images.channels.new`, `images.channels.quickMask`, `images.select.all`, `images.select.none`,
  `images.select.invert`, `images.layers.lock.<id>`.

## Known limits

- With Layers open on a small iOS phone, the canvas keeps less room than the layout budget asks for.
- At the largest text sizes on the Duo outer display the editor's own chrome leaves almost no canvas; with Adjust open
  at the largest accessibility size the canvas has no height left.
- On iOS, panning and pinching a large zoomed image costs slightly more than before this pass.
- Android shows "Search tools" in Effects and All adjustments as well as More; iOS shows it only in More.
- The real unfolded Duo and a real tabletop were checked on iOS only through debug arrangements; Android unfolded was
  checked by resizing a phone emulator.
