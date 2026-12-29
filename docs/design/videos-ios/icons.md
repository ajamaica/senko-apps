# Videos: button icons and test ids (iOS and Android)

Every Videos button carries an icon: icon + label, or icon only with an accessibility label and a tooltip (`help` on
iOS, `EditorTip` on Android). Senko's own features (the "Updated by Senko" banner, every Ask Senko surface) use the ember Senko mark, never
`sparkles` / `AutoAwesome`. Tool icons are ink; only the selected tool is ember with a 12 % ember fill.

## Editor chrome (V2)

| Control | iOS SF Symbol | Android (Material Outlined) | Id (both) |
|---|---|---|---|
| Done (leading, ember; label when it fits) | `checkmark` | `Check` | `videos.editor.done` |
| Undo | `arrow.uturn.backward` | `AutoMirrored.Undo` | `videos.undo` |
| Redo (folds into ⋯ when narrow) | `arrow.uturn.forward` | `AutoMirrored.Redo` | `videos.redo` · folded `videos.menu.redo` |
| Ask Senko (V5; never folds): the mark on phones, an "Ask Senko" pill (mark + label, ember on a 12 % ember capsule) on bars ≥ 600 pt/dp | Senko mark (`SenkoMarkIcon`) | Senko mark (`R.drawable.senko_mark`) | `videos.ask` |
| Share (never folds) | `square.and.arrow.up` | `IosShare` | `videos.share` |
| ⋯ More | `ellipsis` | `MoreHoriz` | `videos.more` |
| Title (tap to rename) | `pencil` (trailing hint) | `Edit` | `videos.editor.title` |
| Save state (Saved / Editing… / Not saved) | — | — | `videos.editor.saveState` |
| Detail (`duration · W × H · fps`) | — | — | `videos.editor.detail` |
| Android bar container | — | — | `videos.editor.bar` |
| Monitor / timeline panel | — | — | `videos.monitor`, `videos.timeline.panel`, `videos.timeline.ready` |
| Transport (in the viewer bar; Play is a 38 pt/dp ember disc in a 44 pt / 48 dp target) | `backward.frame` / play ring / `forward.frame` | `SkipPrevious` / `PlayArrow`·`Stop` / `SkipNext` | `videos.transport.previous`, `.play`, `.next` |
| Viewer bar: playhead timecode (ember, leading) and sequence length (trailing) | — (text) | — (text) | `videos.timecode`; Android also `videos.viewer.bar`, `videos.timecode.length`, `videos.viewer.trailing` |
| Empty preview (no sentence; spoken "Preview is empty") | `film` (quiet, 45 % white) | `Movie` | `videos.monitor` |

### Share menu (`videos.share.<format>`)

| Format | iOS | Android | Id |
|---|---|---|---|
| H.264 | `film` | `Movie` | `videos.share.h264` |
| ProRes | `film.stack` | `VideoLibrary` | `videos.share.prores` |
| Motion JPEG | `photo.on.rectangle.angled` | `Collections` | `videos.share.mjpeg` |
| DNxHR | `rectangle.stack` | `Layers` | `videos.share.dnxhr` |
| GIF | `photo.stack` | `Gif` | `videos.share.gif` |
| WAV | `waveform` | `GraphicEq` | `videos.share.wav` |
| Project with media | `archivebox` | `Inventory2` | `videos.share.project` |
| Share / Save to Files (Android action step) | system share sheet | `IosShare` / `SaveAlt` | `videos.share.send`, `videos.share.save` |

On an empty sequence the video formats are disabled under "Add a clip to export a video"; the project bundle stays.

### ⋯ menu (`videos.menu.<action>`)

On iOS these are in the Project menu, which the title opens: History, Project settings and Relink media keep their id and
icon there; renaming is the menu's name field (`videos.projectMenu.name`), Delete `videos.projectMenu.delete`; Audio mixer
and Editing tools are the strip's Audio and Tools, and Redo is always in the bar.

| Item | iOS | Android | Id |
|---|---|---|---|
| Redo (only when folded) | `arrow.uturn.forward` | `AutoMirrored.Redo` | `videos.menu.redo` |
| History (compact, landscape and tabletop; wide uses the inspector's History tab) | `clock.arrow.circlepath` | `Outlined.History` | `videos.menu.history` · sheet `videos.history`, rows `videos.history.row.<n>`, Done `videos.history.done` |
| Rename… | `pencil` | `Edit` | `videos.menu.rename` |
| Project settings… | `gearshape` | `Settings` | `videos.menu.settings` |
| Audio mixer | `slider.vertical.3` | `Tune` | `videos.menu.mixer` |
| Editing tools | `wrench.and.screwdriver` | `Build` | `videos.menu.tools` |
| Relink media (n) | `exclamationmark.triangle` | `Warning` | `videos.menu.relink` |
| Delete Video… (destructive, confirms) | `trash` | `Delete` | `videos.menu.deleteVideo` · Android confirm `videos.delete.confirm` |

History: the kit's `EditorHistorySheet` (Done `checkmark`). The base row "Opened" shows `film` (Android `Outlined.Movie`); a step shows a dot, the current one the ember fill and outline, undone steps greyed below it. An Ask Senko step ("Senko edit", V5) shows the ember Senko mark instead of the dot; the rows that get it are `history-labels.json`'s top-level `senko` list. Android tags the mark `videos.history.row.<n>.senko`.

Rename: Android kit `EditorRenameDialog` (`Close`, `Check`), with `videos.rename.field`, `videos.rename.confirm` and
`videos.rename.cancel`.

### Banners

| Banner | iOS | Android | Ids |
|---|---|---|---|
| Updated by Senko (Undo takes back the agent's whole run, V5) | Senko mark; Undo `arrow.uturn.backward`, dismiss `xmark` (icon only) | Senko mark; `AutoMirrored.Undo`, `Close` | `videos.editor.senkoBanner`, `.undo`, `.dismiss` |
| Voice-over | `mic.fill`; Stop and save `record.circle`, Discard `trash` | `Mic`; `RadioButtonChecked`, `Delete` | `videos.editor.recording`, `.stop`, `.discard` |
| Transfer | `arrow.down.circle`; Cancel transfer `xmark.circle` (icon only) | `Downloading`; `Cancel` | `videos.editor.transfer`, `.cancel` |
| Working · n % | `gearshape.2`; Stop `stop.circle` | `Settings`; `StopCircle` | `videos.editor.progress`, `.stop` |

### Tool strip / rail (`videos.tool.<name>`, container `videos.tools`)

| Tool | iOS | Android | Id |
|---|---|---|---|
| Media | `photo.on.rectangle` | `PhotoLibrary` | `videos.tool.media` |
| Clip | `slider.horizontal.3` | `Tune` | `videos.tool.clip` |
| Split | `scissors` | `ContentCut` | `videos.tool.split` |
| Effects | `camera.filters` | `Tonality` | `videos.tool.effects` |
| Audio | `waveform` | `GraphicEq` | `videos.tool.audio` |
| Tools | `wrench.and.screwdriver` | `Build` | `videos.tool.tools` |

Wide windows: the tool column on the left (60 pt/dp, 52 pt/dp tiles; the active tool on a raised tile with an ember tint)
has no Media tool (the inspector's Media tab replaces it), and Clip selects the
inspector's Properties tab. On iOS the strip, the rail and the tool column are disabled while closing the open form
would lose a change, and the media list while any form is open; on Android all of them while any form is open. Disabled,
not only untouchable, so VoiceOver cannot activate them.

### Wide inspector (V4, `videos.inspector`, 320 pt beside the monitor)

| Control | iOS | Android | Id |
|---|---|---|---|
| Media tab (the media list, `videos.mediaColumn.*`) | `photo.on.rectangle` | `PhotoLibrary` | `videos.inspector.tab.media` |
| Properties tab (the open form, Editing tools, or the selected clip `videos.inspector.clip`) | `slider.horizontal.3` | `Tune` | `videos.inspector.tab.properties` |
| History tab (the kit's list, rows `videos.history.row.<n>`) | `clock.arrow.circlepath` | `Outlined.History` | `videos.inspector.tab.history` |
| Properties with nothing selected: the project summary (Name, Size, Frame rate, Length (duration)) | — | — | `videos.inspector.project`, rows `videos.inspector.project.<name\|size\|frameRate\|length>` |
| Project settings (summary button, opens `sequence.settings`) | `gearshape` | `Settings` | `videos.inspector.project.settings` |

A project with no clips opens on the Media tab (unless another tab was chosen for it this session). `videos.inspector.empty`
is gone.

Forms open in Properties with the tool panel's header; Share stays a sheet. Entering wide moves an open form or Editing
tools inline (History becomes the History tab; a Media or Clip panel becomes its tab and closes); leaving wide puts the form
or tools back in the tool panel (landscape: a sheet) with their values, page and typing.

Tool panel (iOS; one header in the panel, the inspector and landscape's sheet), `videos.panel.<session>`: a command's id
(`videos.panel.effects.setParam`), `videos.panel.videos.title`, `videos.panel.videos.transition`, `videos.panel.clip`,
`videos.panel.tools`, and `videos.panel.tools/cmd:<command>` for a command opened from All editing commands. Its buttons are
the shell's: `studio.panel.cancel` (`xmark`), `studio.panel.apply` (`checkmark`), `studio.panel.close` (`xmark`),
`studio.panel.back` (`chevron.backward`). Editing tools' pages are `videos.tools.page.<scopes|keyframes|multicam|tracking|speech|allCommands>`
(trailing `chevron.forward`); All editing commands searches with `videos.tools.search` and shows the chosen command's form
in place (Cancel goes back to the list). DEBUG only: `videos.debug.toggleCompact` (`rectangle.portrait.arrowtriangle.2.outward`,
`-videosUITestLayoutToggle YES`) lays the editor out as compact and back.

Android (V4 Task 8) uses the same ids. Its open form has one host in every arrangement (`VideoFormPanel`: bottom panel,
landscape side column, or drawn over Properties' slot in wide), so a layout change keeps its values, typing and eyedropper;
another tab parks it. Editing tools' page lives on the model (`VideosModel.toolsPage`) and shows in the sheet or inline with
Back (`Outlined.ArrowBack`, `videos.tools.back`); All editing commands is its page there (`videos.tools.search`), and a pick
opens the command's raw form as the open form (it is not pushed inside the tools as on iOS). Device tests flip the layout with
`VideosLayout.wideMinWidthOverride` (300 dp for wide, past any screen for compact) instead of a toggle button.

### Tabletop and keys (V4)

Tabletop adds no controls: the same ids sit on the upright half (monitor, `videos.preview.*`) and the flat half
(the viewer bar, `videos.timeline.panel`, context bar, `videos.tools`). The keyboard host has no visible control: iOS
`VideoKeyCommandHost` (invisible first responder), Android the focus target `videos.editor.keys`. DEBUG only:
`videos.debug.timelineState` (`-videosUITestTimelineProbe YES`) reads `mode`, `zoom`, `leading` and `typing` for tests.

### Library

| Control | iOS | Android | Id |
|---|---|---|---|
| Add menu | `plus` | `Add` | `videos.add` |
| New Video / Import Project… | `film` / `square.and.arrow.down` | `Movie` / `FileOpen` | `videos.add.new`, `videos.add.import` |
| Empty library New Video | `plus` | `Add` | `videos.empty.new` |
| Project row | — | — | `videos.project.<title>` |

### Media and Clip panels (`videos.media.*`)

Media: an "Import from" row of three tiles, an ember icon over each label: Photos `photo.on.rectangle` / `PhotoLibrary`
(`videos.media.photos`, spoken "From Photos"), Files `folder` / `Folder` (`videos.media.files`, "From Files"), Record `mic` /
`Mic` (`videos.media.record`, "Record voice-over"); then Project media, or with nothing imported a dashed box
(`videos.media.empty`); then Color clip `paintpalette` / `Palette` (`videos.media.colorClip`), Title
`textformat` / `Title` (`videos.media.title`), Relink missing media `exclamationmark.triangle` / `Warning`.
The wide layout's media column repeats these rows as `videos.mediaColumn.*`, so each control has one id while the
Media panel is open over it.
Clip: the header (`videos.clip.header`: first filmstrip tile or the clip's colour with its type glyph, name,
`V1 · in – out`); Sound: Volume slider (`videos.clip.volume`, dB) and Audio gain `speaker.wave.2` / the command's icon
(`videos.clip.audioGain`); Timing: Speed slider (`videos.clip.speed`, %), Speed options `gauge.with.dots.needle.67percent` /
`Speed` (`videos.clip.speedOptions`), Trim `crop` / `Crop` (`videos.clip.trim`); Effects: each applied effect
`camera.filters` / `Tonality` (`videos.clip.effect.<n>`) and Add effect (`videos.clip.addEffect`, Android `Add`); then Ask
Senko (Senko mark, `videos.clip.askSenko`), Move `arrow.left.and.right`, Split at playhead `scissors`, Fit to frame
`arrow.up.left.and.arrow.down.right` (Android `CropFree`), Trim start later / end earlier `arrow.right.to.line` /
`arrow.left.to.line` (Android `East` / `West`), then the rows below. The sliders' typed values are `<id>.value`.

## Forms, panels and tools (iOS)


Only system alert actions (OK, Delete, Cancel in the delete and error alerts) are text. `VideoControlsTests.testNoTextOnlyButtons`
scans `src/ios/Videos/UI/*.swift` and fails on any other text-only button.

| Action | SF Symbol | Where |
|---|---|---|
| Apply | `checkmark` | every command form: iOS the panel header, `studio.panel.apply`; Android at the bottom, `videos.panel.apply` |
| Create | `plus` | New video; Android also Color clip, Title and Create mask, whose iOS forms have the header's Apply |
| Cancel / close a panel | iOS `xmark` (panel header), `chevron.down` (Media, New video); `xmark` (eyedropper prompt, transfer banner) | `studio.panel.cancel`, `studio.panel.close`, `videos.panel.close`, `videos.preview.sampling.cancel` |
| Done | `checkmark` | editor header |
| Fit timeline | `arrow.up.left.and.arrow.down.right` | timeline toolbar (icon only) |
| Zoom out / in | `minus.magnifyingglass` / `plus.magnifyingglass` | timeline toolbar |
| + Media / Add media slot / "+" tile | `plus` | timeline toolbar, empty first lane, after the last clip |
| New Video | `plus` | empty library |
| Previous / next frame | `minus` / `plus` | timecode fields (icon only) |
| Use playhead | `arrow.down.to.line` | timecode fields |
| Eyedropper | `eyedropper` | color rows |
| Custom color | `paintpalette` | color rows (system picker) |
| Add entry | `plus.circle` | All editing commands lists |
| Remove entry | `minus.circle` | All editing commands lists |
| Add point / Remove point | `plus.circle` / `minus.circle` | curve parameters |
| Add vertex | `point.3.connected.trianglepath.dotted` | All editing commands paths |
| Remove vertex | `minus.circle` | All editing commands paths |
| Delete mask | `trash` | Mask controls |
| Delete clip | `trash` | Clip panel |
| Add effect | `camera.filters` | Clip panel, empty Effect controls |
| Create mask | `plus` (empty state) · `circle.dashed` (Clip panel) | |
| Stop and save / Discard (voice-over) | `record.circle` / `trash` | recording banner |
| Stop (export) | `stop.circle` | progress banner |
| Export HDR · PQ HEVC | `square.and.arrow.up` | Editing tools |
| Relink | `link` | Editing tools › Missing media |
| Import a timeline / Export a timeline | `square.and.arrow.down` / `square.and.arrow.up` (formats `doc`) | Editing tools |
| Record voice-over / Stop and place / Discard recording | `mic` / `stop.circle` / `trash` | Record and transcribe |
| Transcribe | `captions.bubble` | Record and transcribe |
| Read current frame / Refresh cameras | `arrow.clockwise` | Color scopes, Multi-camera |
| Keyframe (jump) / Add or remove at playhead | `diamond.fill` / `diamond` | Keyframe graph |
| Apply value and interpolation / Delete keyframe | `checkmark` / `trash` | Keyframe graph |
| Create camera source / switch / Cut to | `plus.rectangle.on.rectangle` / `video` / `scissors` | Multi-camera |
| Track mask | `scope` | Mask tracking |

Panel headers (`EditorPanelHeader`, ember glyph): Media `photo.on.rectangle`, New video `film`; on Android also Clip, and
curated commands their `symbol` in `src/shared/videos/ui/command-labels.json`. The iOS tool panel's header has a title only.

## Preview (V3)

Behaviour: [Preview and timeline interaction (V3)](../videos.md#preview-and-timeline-interaction-v3). The box, handles,
guides and chip are drawn by the editor kit's `EditorTransformBox` (iOS `Views/EditorKit/EditorTransformBox.swift`,
Android `ui/editor/EditorTransformBox.kt`); the ids below are invisible accessibility marks over them.

| Control | iOS | Android | Id (both) |
|---|---|---|---|
| Selected item's box (label: the layer or clip name; value: the chip) | — (drawn) | — (drawn) | `videos.preview.box` |
| Corner handles / rotate knob | — (drawn) | — (drawn) | `videos.preview.handle.topLeft`, `.topRight`, `.bottomRight`, `.bottomLeft`, `.rotate` |
| Snap guide (while one shows) | — (drawn) | — (drawn) | `videos.preview.guide` |
| Size / percent / degrees chip | — (text) | — (text) | `videos.preview.chip` |
| Keyframe at playhead (icon only, 44 pt / 48 dp, paper disc; selected when filled) | `diamond` / `diamond.fill` | `EditorGlyphs.Keyframe` / `.KeyframeFilled` (kit rhombus) | `videos.preview.keyframe` |
| Motion path keyframe dot | — (drawn) | — (drawn) | `videos.preview.path.dot` |
| Mask path / vertex / tangent handles | — (drawn) | — (drawn) | `videos.preview.mask.path`, `.mask.vertex.<n>`, `.mask.in.<n>`, `.mask.out.<n>` |
| Effect point crosshair | — (drawn) | — (drawn) | `videos.preview.point.<param>` |
| Inline title field | — | — | `videos.preview.titleField` |
| Inline title Done (ember disc, icon only, tooltip "Done") | `checkmark` | `Check` | `videos.preview.titleDone` |
| Exact values disclosure (collapsed by default) | `number` | `Numbers` + `ExpandMore` / `ExpandLess` | `videos.form.exactValues` |

### Title panel (`videos.panel.title`)

| Control | iOS | Android | Id (both) |
|---|---|---|---|
| Panel header | — (title only) | `Title` | iOS `videos.panel.videos.title`, Android `videos.panel.header` |
| Clip panel ▸ Title (clips with a text layer) | `textformat` | `Title` | `videos.clip.title` |
| Media ▸ Title (adds a title and starts typing) | `textformat` | `Title` | `videos.media.title` |
| Text, Font, Style, Size, Duration | — | — | `videos.panel.title.text`, `.font`, `.style`, `.size`, `.duration` (typed value `.value`) |
| Color (swatches, eyedropper, Custom…) | `eyedropper`, `paintpalette` | `Colorize`, `Palette` | `videos.panel.title.color` |
| Alignment (segmented, icon only with labels) | `text.alignleft`, `text.aligncenter`, `text.alignright` | `AutoMirrored.FormatAlignLeft`, `FormatAlignCenter`, `AutoMirrored.FormatAlignRight` | `videos.panel.title.align` (Android also `.align.left`, `.center`, `.right`) |
| Background toggle / Background color | — | — | `videos.panel.title.background`, `.background.color` |

## Timeline (V3)

| Control | iOS SF Symbol | Android (Material Outlined, Task 11) | Id (both) |
|---|---|---|---|
| Playhead head (ember 14 × 18, hit 44 pt / 48 dp; drag scrubs, VoiceOver and TalkBack adjust a frame) | — (drawn) | — (drawn) | `videos.timeline.playhead` |
| Clip (video: filmstrip; title: plum; sound: olive with its waveform; name on a scrim chip) | `film` / `textformat` / `waveform` glyph | `Movie` / `TextFields` / `GraphicEq` | `videos.timeline.clip.<clip id>` |
| Track header (glyph + verbatim V1, V2, A1; spoken: the engine's track name) | `film` / `textformat` (titles only) / `waveform` | `Movie` / `TextFields` / `GraphicEq` | — |
| Toolbar (48 pt/dp, pinned above the tracks) | — | — | `videos.timeline.toolbar` |
| + Media (always there; filled ember when empty, raised once there are clips; spoken "Add media") | `plus` + "Media" | `Add` + "Media" | `videos.timeline.addMedia` |
| Split / Duplicate / Delete for the selected clip (wide and landscape toolbar, icon only) | `scissors` / `plus.square.on.square` / `trash` | `ContentCut` / `LibraryAdd` / `Delete` | `videos.timeline.split`, `.duplicate`, `.delete` |
| Zoom slider (wide) | — | — | `videos.timeline.zoomSlider` |
| Add media slot (empty project, dashed ember, "Photos, Files or a recording" where it fits) | `plus` | `Add` | `videos.timeline.addSlot` |
| "+" tile after the last clip (dashed, 26 past the clip's end; moves the playhead to the end, then opens Media) | `plus` | `Add` | `videos.timeline.addEnd` |
| Trim grips (ember 12 pt, hit 48) | — (drawn) | — (drawn) | `videos.timeline.trim.in`, `videos.timeline.trim.out` |
| Ripple trim toggle (toolbar, icon only; ember + 12 % fill when on) | `arrow.left.and.right.square` | `SwapHoriz` | `videos.timeline.ripple` |
| Add transition ("+" chip at a cut, icon only) | `plus` | `Add` | `videos.timeline.addTransition.in`, `.out` |
| Transition chip (the type's icon, below) | per type | per type | `videos.timeline.transition.<transition id>` |
| Transition panel (header) | `rectangle.on.rectangle.angled` | `Layers` | `videos.panel.transition` |
| Duration slider (frames, 2…min(60, shorter clip)) | — | — | `videos.panel.transition.duration` (typed value `.value`) |
| In / Out point flags on the ruler (V4; ember 2 pt/dp, never take touches; label "In point" / "Out point", value the timecode) | — (drawn) | — (drawn) | `videos.timeline.in`, `videos.timeline.out` |
| In–out band (12 % ember, when out is after in) | — (drawn) | — (drawn) | Android `videos.timeline.inOut` (iOS: no id) |
| Remove transition (error tint) | `trash` | `Delete` | `videos.panel.transition.remove` |
| Transition type | per type | per type | `videos.panel.transition.type.<effect id>` |

Transition type icons (`VideoTransitionStyle`, source `src/shared/videos/ui/transition-icons.json`): one per catalog id,
unique within its folder; the folder's icon only for an id FilmCraft adds later, then the fallback. Android names are
`Icons.Outlined.<name>` (material-icons-extended; `_3dRotation` is the library's name for 3D rotation), except
`RotateLeft` and `RotateRight`, which use their `Icons.AutoMirrored.Outlined` versions (the plain ones are deprecated), and
`Filled.Circle` (Dip to Black: a solid disc, as iOS's `circle.fill`, where the outlined `Circle` is the same ring as Dip to
White's `RadioButtonUnchecked`).
The Android JVM test `VideoTimelineTest.transitionIconsOneEachPerFolder` checks every name against the library and
rasterizes the glyphs: no two in a folder may overlap by 80 % or more (intersection over union).

| Folder (fallback) | iOS SF Symbol | Android (Material Outlined) |
|---|---|---|
| Animation | `rectangle.2.swap` | `SwapHorizontalCircle` |
| Dissolve | `circle.lefthalf.filled` | `Gradient` |
| Grunge & Distort | `waveform.path.ecg.rectangle` | `BrokenImage` |
| Immersive Video | `view.3d` | `Vrpano` |
| Lights & Blurs | `light.max` | `BlurOn` |
| Slide | `rectangle.portrait.and.arrow.right` | `ViewCarousel` |
| Smart Tools | `person.crop.rectangle` | `Psychology` |
| Text | `textformat` | `TextFields` |
| Transformers | `cube.transparent` | `ViewInAr` |
| Wipe | `rectangle.righthalf.inset.filled` | `VerticalSplit` |
| Anything else | `rectangle.on.rectangle.angled` | `Layers` |

| Id | Name | Folder | iOS SF Symbol | Android (Material Outlined) |
|---|---|---|---|---|
| `block_motion` | Block Motion | Animation | `square.grid.2x2` | `GridView` |
| `flip_motion` | Flip Motion | Animation | `arrow.left.and.right.righttriangle.left.righttriangle.right` | `Flip` |
| `fold_motion` | Fold Motion | Animation | `book` | `AutoStories` |
| `pop_motion` | Pop Motion | Animation | `arrow.up.left.and.arrow.down.right` | `OpenInFull` |
| `pull_motion` | Pull Motion | Animation | `arrow.left.to.line` | `FirstPage` |
| `spin_motion` | Spin Motion | Animation | `arrow.clockwise` | `RotateRight` |
| `spring_motion` | Spring Motion | Animation | `arrow.up.arrow.down` | `SwapVert` |
| `travel_motion` | Travel Motion | Animation | `airplane` | `Flight` |
| `additive_dissolve` | Additive Dissolve | Dissolve | `plus.circle` | `AddCircleOutline` |
| `blur_dissolve` | Blur Dissolve | Dissolve | `drop.halffull` | `BlurOn` |
| `burn_alpha` | Burn Alpha | Dissolve | `flame` | `LocalFireDepartment` |
| `cross_dissolve` | Cross Dissolve | Dissolve | `circle.lefthalf.striped.horizontal` | `Contrast` |
| `dip_to_black` | Dip to Black | Dissolve | `circle.fill` | `Filled.Circle` |
| `dip_to_color` | Dip to Color | Dissolve | `paintpalette` | `Palette` |
| `dip_to_white` | Dip to White | Dissolve | `circle` | `RadioButtonUnchecked` |
| `film_dissolve` | Film Dissolve | Dissolve | `film` | `Movie` |
| `luma_fade` | Luma Fade | Dissolve | `sun.min` | `Brightness6` |
| `morph_cut` | Morph Cut | Dissolve | `person.crop.circle` | `Face` |
| `mosaic_transition` | Mosaic | Dissolve | `square.grid.3x3` | `GridOn` |
| `chaos` | Chaos | Grunge & Distort | `tornado` | `Tornado` |
| `earthquake` | Earthquake | Grunge & Distort | `waveform.path` | `Vibration` |
| `flicker` | Flicker | Grunge & Distort | `lightbulb` | `Lightbulb` |
| `glass` | Glass | Grunge & Distort | `diamond` | `Diamond` |
| `glitch` | Glitch | Grunge & Distort | `bolt.horizontal` | `ElectricBolt` |
| `grunge` | Grunge | Grunge & Distort | `scribble` | `Gesture` |
| `kaleidoscope` | Kaleidoscope | Grunge & Distort | `hexagon` | `Hexagon` |
| `liquid_distortion` | Liquid Distortion | Grunge & Distort | `drop` | `WaterDrop` |
| `tv_power` | TV Power | Grunge & Distort | `tv` | `Tv` |
| `vhs_damage` | VHS Damage | Grunge & Distort | `recordingtape` | `Voicemail` |
| `vr_chroma_leaks` | VR Chroma Leaks | Immersive Video | `drop.triangle` | `InvertColors` |
| `vr_gradient_wipe` | VR Gradient Wipe | Immersive Video | `rectangle.lefthalf.inset.filled` | `Gradient` |
| `vr_iris_wipe` | VR Iris Wipe | Immersive Video | `camera.aperture` | `Camera` |
| `vr_light_leaks` | VR Light Leaks | Immersive Video | `sun.haze` | `WbTwilight` |
| `vr_light_rays` | VR Light Rays | Immersive Video | `sun.max` | `WbSunny` |
| `vr_mobius_zoom` | VR Mobius Zoom | Immersive Video | `infinity` | `AllInclusive` |
| `vr_random_blocks` | VR Random Blocks | Immersive Video | `square.grid.3x3` | `GridOn` |
| `vr_spherical_blur` | VR Spherical Blur | Immersive Video | `globe` | `Public` |
| `burn_chroma` | Burn Chroma | Lights & Blurs | `flame` | `Whatshot` |
| `chroma_leak` | Chroma Leak | Lights & Blurs | `drop` | `Opacity` |
| `cross_zoom` | Cross Zoom | Lights & Blurs | `arrow.up.left.and.down.right.magnifyingglass` | `ZoomOutMap` |
| `directional_blur_transition` | Directional Blur | Lights & Blurs | `wind` | `Air` |
| `flare` | Flare | Lights & Blurs | `sun.max` | `Flare` |
| `flash` | Flash | Lights & Blurs | `bolt` | `FlashOn` |
| `glow` | Glow | Lights & Blurs | `light.max` | `Highlight` |
| `lens_blur` | Lens Blur | Lights & Blurs | `camera.aperture` | `Camera` |
| `light_leak` | Light Leak | Lights & Blurs | `sun.haze` | `WbTwilight` |
| `light_sweep` | Light Sweep | Lights & Blurs | `rays` | `Fluorescent` |
| `phosphor` | Phosphor | Lights & Blurs | `circle.hexagongrid` | `Grain` |
| `radial_blur` | Radial Blur | Lights & Blurs | `circle.dotted` | `BlurCircular` |
| `ray` | Ray | Lights & Blurs | `light.beacon.max` | `FlashlightOn` |
| `solarize` | Solarize | Lights & Blurs | `sun.min` | `LightMode` |
| `stripe` | Stripe | Lights & Blurs | `line.3.horizontal` | `Reorder` |
| `zoom_blur` | Zoom Blur | Lights & Blurs | `plus.magnifyingglass` | `ZoomIn` |
| `roll_3d` | 3D Roll | Slide | `rotate.3d` | `_3dRotation` |
| `film_roll` | Film Roll | Slide | `film.stack` | `Theaters` |
| `push` | Push | Slide | `arrow.forward.square` | `Start` |
| `roll` | Roll | Slide | `scroll` | `ViewDay` |
| `slide` | Slide | Slide | `rectangle.on.rectangle` | `Slideshow` |
| `split` | Split | Slide | `rectangle.split.2x1` | `VerticalSplit` |
| `stretch` | Stretch | Slide | `arrow.left.and.right` | `Expand` |
| `whip` | Whip | Slide | `wind` | `Air` |
| `motion_camera` | Motion Camera | Smart Tools | `video` | `Videocam` |
| `motion_tween` | Motion Tween | Smart Tools | `point.topleft.down.to.point.bottomright.curvepath` | `Timeline` |
| `shape_dissolve` | Shape Dissolve | Smart Tools | `circle.square` | `Category` |
| `shape_flow` | Shape Flow | Smart Tools | `water.waves` | `Waves` |
| `text_animator` | Text Animator | Text | `textformat.abc` | `Abc` |
| `typewriter` | Typewriter | Text | `keyboard` | `Keyboard` |
| `spin_3d` | 3D Spin | Transformers | `rotate.3d` | `_3dRotation` |
| `spinback_3d` | 3D Spinback | Transformers | `arrow.counterclockwise` | `RotateLeft` |
| `frame` | Frame | Transformers | `square.dashed` | `CropFree` |
| `louver` | Louver | Transformers | `blinds.horizontal.closed` | `Blinds` |
| `mirror_transition` | Mirror | Transformers | `arrow.left.and.right.righttriangle.left.righttriangle.right` | `Flip` |
| `page_peel` | Page Peel | Transformers | `doc.text` | `Description` |
| `slice` | Slice | Transformers | `scissors` | `ContentCut` |
| `wave` | Wave | Transformers | `water.waves` | `Waves` |
| `clock_wipe` | Clock Wipe | Wipe | `clock` | `Schedule` |
| `linear_wipe` | Linear Wipe | Wipe | `rectangle.lefthalf.inset.filled` | `VerticalSplit` |
| `neon_wipe` | Neon Wipe | Wipe | `lightbulb` | `Lightbulb` |
| `panel_wipe` | Panel Wipe | Wipe | `rectangle.split.3x1` | `ViewColumn` |
| `plateau_wipe` | Plateau Wipe | Wipe | `chart.bar` | `BarChart` |
| `radial_wipe` | Radial Wipe | Wipe | `circle.bottomhalf.filled` | `DataUsage` |
| `soft_wipe` | Soft Wipe | Wipe | `cloud` | `Cloud` |
| `star_wipe` | Star Wipe | Wipe | `star` | `StarOutline` |
| `stretch_wipe` | Stretch Wipe | Wipe | `arrow.left.and.right` | `SwapHoriz` |

Folder headers in the type grid use their own strings (iOS `"<Folder> (transition folder)"`, Android
`videos_folder_<slug>`); `office_strings.py check` fails when a folder in the JSON has no key on either platform.

## Context bar and clip menu (V3)

Context bar (phones only; container `videos.context`): the selected clip's name, then each action as an ember icon and
label; a row too narrow for all of them scrolls sideways. Wide and landscape have no context bar: Split, Duplicate and
Delete are on the timeline toolbar (`videos.timeline.<action>`), the rest are Clip list rows.

| Action | iOS SF Symbol | Android (Material Outlined) | Id (both) |
|---|---|---|---|
| Split | `scissors` | `ContentCut` | `videos.context.split` |
| Trim (iOS: its row; `videos.trim.edge`, `.earlier` `chevron.left`, `.later` `chevron.right`, `.value`, `.done` `checkmark`) | `timeline.selection` | `EditorGlyphs.Trim` (In and Out brackets about a clip bar; `Straighten` read as a ruler) | `videos.context.trim` |
| Speed | `gauge.with.dots.needle.67percent` | `Speed` | `videos.context.speed` |
| Volume | `speaker.wave.2` | `AutoMirrored.VolumeUp` | `videos.context.volume` |
| Effects | `camera.filters` | `Tonality` | `videos.context.effects` |
| Duplicate | `plus.square.on.square` | `LibraryAdd` | `videos.context.duplicate` |
| Delete | `trash` | `Delete` | `videos.context.delete` |
| Ask Senko (V5, last; off screen until scrolled on narrow phones) | Senko mark, ember | Senko mark, ember | `videos.context.askSenko` |

Long-press menu on a clip tile or the selected preview box (container `videos.menu`; iOS popover, Android
`DropdownMenu`). The header ⋯ menu's Delete Video… is `videos.menu.deleteVideo`, so the ids never collide.

| Action | iOS SF Symbol | Android (Material Outlined) | Id (both) |
|---|---|---|---|
| Cut | `arrow.up.doc.on.clipboard` | `ContentPasteGo` | `videos.menu.cut` |
| Copy | `doc.on.doc` | `ContentCopy` | `videos.menu.copy` |
| Paste (disabled until a Cut or Copy) | `doc.on.clipboard` | `ContentPaste` | `videos.menu.paste` |
| Duplicate | `plus.square.on.square` | `LibraryAdd` | `videos.menu.duplicate` |
| Split (playhead inside the clip) | `scissors` | `ContentCut` | `videos.menu.split` |
| Delete (error tint) | `trash` | `Delete` | `videos.menu.delete` |
| Ask Senko (V5, own section, last; the panel opens 0.35 s after the menu closes) | Senko mark, ember | Senko mark, ember | `videos.menu.askSenko` |

The same actions are VoiceOver `accessibilityActions` and TalkBack `customActions` on every clip tile and on the preview
box; on iOS each action button carries its `systemImage` (`VideoControlsTests.testNoTextOnlyButtons`).

## Ask Senko (V5)

The panel is the kit's `EditorChatPanel` (iOS `Views/EditorKit/EditorChatPanel.swift`, Android
`ui/editor/panel/EditorChatPanel.kt`) with the prefix `videos.ask`. The ids after the prefix are the shared list in
`src/shared/editor/chat-panel-ids.json`, the same on both platforms; the panel and its glyphs are the kit's, so this table
names only what Videos adds. Entry points: header `videos.ask`, context bar `videos.context.askSenko` (phones), Clip list
`videos.clip.askSenko`, clip menu `videos.menu.askSenko` (above).

| Part | iOS | Android | Id |
|---|---|---|---|
| Panel | — | — | `videos.ask.panel` |
| Header: model, size toggle | kit glyphs | kit glyphs | `videos.ask.header`, `.model`, `.expand`, `.collapse` |
| Close (icon only, label "Close") | `xmark.circle.fill` | `Outlined.Close` | `videos.ask.close` |
| Context line ("Project · Whole sequence · 00:00:00:12") | Senko mark, ember | Senko mark, ember | `videos.ask.context` |
| Chip ("Title · …", "Clip · …", "In–Out · …") and its ✕ ("Remove Selection") | Senko mark; `xmark.circle.fill` | Senko mark; `Outlined.Close` | `videos.ask.chip`, `videos.ask.chip.remove` |
| Transcript | — | — | `videos.ask.transcript` |
| Open AI Settings | `gearshape` | `Outlined.Settings` | `videos.ask.settings` |
| "Updated by Senko" | — | — | `videos.ask.updated` |
| Undo (the whole message) | Senko mark + `arrow.uturn.backward` | Senko mark + `AutoMirrored.Outlined.Undo` | `videos.ask.undo` |
| "The video changed since, so Undo is off." | — | — | `videos.ask.undoOff` |
| Composer: field, Send / Stop | — ; arrow up / stop | — ; `ArrowUpward` / `Stop` | `videos.ask.field`, `videos.ask.send` / `videos.ask.stop` |

DEBUG seams (iOS): `-videosAskFake YES|slow` (the scripted chat, `ScriptedEditorChatProvider`: a fade into V1's first clip,
then its answer; `slow` waits 2 s between events; `long` runs a longer script), `-videosUITestOpen ask` (opens the panel where the header's button folds
into the system's overflow: tabletop and the wide seam on a folded Duo), `-videosUITestInOut "24,72"` (in and out marked),
`-videosUITestSenkoUpdate 3` (three agent cuts under a held banner; `"2,own,1"` puts an own cut between them). On Android
the DEBUG intent extra `videosAskFake` (a `ScriptedEditorTurns` script) selects the scripted chat; device tests drive agent
steps through action 16 with `VideoUpdates.changed()`.

## Form and tool test ids (Android mirrors them as `testTag`s with `testTagsAsResourceId`)

| Group | Ids |
|---|---|
| Panels | `videos.panel.header`, `videos.panel.close`; Android forms also `videos.panel.apply`; iOS forms `videos.panel.<session>` and `studio.panel.{cancel,apply,close,back}` |
| Curated forms | `videos.form.<command>.<param>` (e.g. `videos.form.clip.audioGain.db`); per axis `.x` / `.y` (`videos.form.masks.add.center.x`, `videos.form.masks.add.size.y`); a slider's typed value `<id>.value`; a color row's eyedropper `<id>.eyedropper`; a timecode field's `<id>.previous`, `<id>.next`, `<id>.playhead`; Move with several clips `videos.form.timeline.move.moves.<clip>`; Effect controls `videos.form.effects.setParam.effect`, `.<param>`, `.keyframe`; Mask controls `videos.form.masks.set.mask`, `.delete` |
| Editing tools | `videos.tools.done` (Android), `videos.tools.gpu`, `videos.tools.hwDecoding`, `videos.tools.forceReplacement`, `videos.tools.speech.language`, `videos.tools.speech.captions`, `videos.tools.scopes.kind`, `videos.tools.keyframes.{effect,parameter,component,frame,value,interpolation}`, `videos.tools.multicam.{method,audio}`, `videos.tools.tracking.{direction,method,frames}`; Working space `videos.form.sequence.settings.workingSpace` |
| New video | `videos.new.name`, `videos.new.format.{landscape,portrait,square}`, `videos.new.fps`, `videos.new.create` |
| Eyedropper | `videos.preview.sampling` (the monitor's crosshair state), `videos.preview.sampling.cancel` |
| Raw form (All editing commands, Android) | `videos.form.raw.<field>` |
| Timeline toolbar | `videos.timeline.toolbar`, `.addMedia`, `.split`, `.duplicate`, `.delete`, `.ripple`, `.zoomOut`, `.zoomSlider`, `.zoomIn`, `.fit`; `videos.timeline.addSlot`, `.addEnd` (both platforms) |
| Form host (Android) | `videos.panel` (bottom panel on phones, 360 dp side column in wide/landscape) |
| Other | `videos.screen`, `videos.list` (Android), `videos.close`, `videos.status`, `videos.status.live` (Android) |

## Forms, panels and tools (Android, Material Outlined)

The same ids as `testTag`s. Apply `Check`, Create `Add`, close a panel `KeyboardArrowDown` (`EditorPanelHeader`), Done `Check`,
Fit timeline `FitScreen` / zoom `ZoomOut` · `ZoomIn` (icon only on the timeline toolbar, `EditorTip`; `videos.timeline.fit`, `.zoomOut`, `.zoomIn`),
previous / next frame `Remove` / `Add` (icon only, `EditorTip`), Use playhead `VerticalAlignBottom`, eyedropper `Colorize`,
Custom color `Palette`, Add / Remove entry and point `AddCircleOutline` / `RemoveCircleOutline`, Add vertex `Polyline`,
Bézier handles `Timeline`, Vertex `ExpandMore`/`ExpandLess`, Delete mask / clip / keyframe and Discard recording `Delete`,
Export HDR and Export a timeline `IosShare`, Import a timeline `FileDownload`, Relink `Link`, Record `Mic`, Stop and place
`StopCircle`, Transcribe `ClosedCaption`, Read current frame / Refresh cameras `Refresh`, keyframes `Diamond`, Create camera
source `AddToQueue`, switch angle `Videocam`, Cut to `ContentCut`, Track mask `CenterFocusStrong`; curated commands use the
table's `icon` (command-labels.json), Effect controls `Tune`, New video `Movie`. `VideoColorsSourceTest.noTextOnlyButtons`
scans `videos/*.kt`. Tool forms open in an in-editor panel (`videos.panel`): bottom on phones, trailing in wide windows.
