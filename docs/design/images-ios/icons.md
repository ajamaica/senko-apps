# Photos (Images) glyphs

Every glyph the Photos editor uses on iOS (SF Symbols) and Android (Material Icons, `Icons.Outlined`), read from the code,
not from memory. The two platforms share the tool registry (`src/shared/images/ui/tools.json`); everything else is named
here side by side. A dash means the surface has no glyph on that platform. The Senko mark is never a symbol:
`SenkoMarkIcon` on iOS, `R.drawable.senko_mark` on Android.

Sources: iOS `src/ios/Images/**` (`Core/ImagesTypes.swift`, `UI/ImagesEditorView.swift`, `UI/ImagesVectorControls.swift`,
`UI/ImagesCommandForm.swift`, `UI/ImagesImageSizeSheet.swift`, `UI/ImagesControlStyles.swift`, `UI/ImagesLibraryView.swift`,
`UI/ImagesLayersPanel.swift`, `UI/ImagesLayerRow.swift`, `UI/ImagesHistoryPanel.swift`, `UI/ImagesWideChrome.swift`);
Android `src/android/app/src/main/java/com/usesenko/app/images/ui/` (`ImagesScreen.kt`, `ImagesCommandControls.kt`,
`ImagesVectorControls.kt`, `ImagesToneControls.kt`, `ImagesControls.kt`, `ImagesLayersPanel.kt`, `ImagesHistoryPanel.kt`,
`ImagesWideChrome.kt`). Rules: every button has an icon and a label, or
an icon with an accessibility label; selected state is ember text on a 12% ember fill; no `sparkles` / `AutoAwesome`.

## Tools (`tools.json`)

`ImagesTool.supported` (iOS) and `toolIcon(id)` (Android) both read these rows; ImagesChromeTests / ImagesChromeTest keep
them equal to the JSON. Test id on both: `images.tool.<id>`. `erase` is wide-only (`wideOnly`: on the phone Erase is
Brush's Paint/Erase segment); `layers` is phone-only (`phoneOnly`: the wide layout keeps Layers always open in its right
panel); `move`, `selection` and `crop` open the canvas toolbar and bars below, not a panel.

| id | Label | iOS SF Symbol | Android icon |
| --- | --- | --- | --- |
| `move` | Move | `arrow.up.and.down.and.arrow.left.and.right` | `OpenWith` |
| `selection` | Select | `rectangle.dashed` | `HighlightAlt` |
| `crop` | Crop | `crop` | `Crop` |
| `paint` | Brush | `paintbrush.pointed` | `Brush` |
| `erase` | Erase | `eraser` | `AutoFixOff` |
| `text` | Text | `textformat` | `TextFields` |
| `paths` | Paths | `point.topleft.down.curvedto.point.bottomright.up` | `Polyline` |
| `adjustments` | Adjust | `slider.horizontal.3` | `Tune` |
| `effects` | Effects | `camera.filters` | `FilterVintage` |
| `layers` | Layers | `square.3.layers.3d` | `Layers` |
| `channels` | Channels | `rectangle.split.3x1` | `ViewWeek` |
| `commands` | More | `square.grid.2x2` | `Apps` |

The panel header repeats the tool glyph in ember (iOS `ImagesPanelHeader`) beside the title, with a `chevron.down`
(`Close tool`) / `KeyboardArrowDown` (`Close panel`) button at the trailing edge.

## Header

| Item | Label (accessibility) | iOS | Android |
| --- | --- | --- | --- |
| Done (leading) | Done | `checkmark` + text | `Check` + text |
| Undo | Undo | `arrow.uturn.backward` | `AutoMirrored.Undo` |
| Redo | Redo | `arrow.uturn.forward` | `AutoMirrored.Redo` |
| Ask Senko, phone and tabletop (`images.ask`; selected while the panel is open) | Ask Senko | Senko mark in ember, 44pt | `senko_mark` in ember, 48dp |
| Ask Senko pill, wide (`images.ask`) | Ask Senko | Senko mark + Ask Senko, ember on a 12% ember capsule | `senko_mark` + Ask Senko, same capsule |
| Share (shown from the width where it fits) | Share | `square.and.arrow.up` | `IosShare` |
| More `⋯` | Image actions | `ellipsis` | `MoreHoriz` |
| Title edit hint (beside the name) | none | `pencil` | `Edit` (14dp) |
| Saved / Editing… / Not saved | text only | none | none |

## `⋯` menu

| Row | iOS | Android |
| --- | --- | --- |
| Rename… | `pencil` | `Edit` |
| History… (compact and tabletop only; wide has the History tab) (`images.menu.history`) | `clock.arrow.circlepath` | `History` |
| Image Size… | `arrow.up.left.and.arrow.down.right` | `AspectRatio` |
| Image (submenu) | `photo` | `Image` + `AutoMirrored.ArrowRight` |
| Rotate 90° Clockwise | `rotate.right` | `AutoMirrored.RotateRight` |
| Rotate 90° Counterclockwise | `rotate.left` | `AutoMirrored.RotateLeft` |
| Rotate 180° | `arrow.clockwise` | `Replay` |
| Flip Horizontal | `arrow.left.and.right.righttriangle.left.righttriangle.right` | `Flip` |
| Flip Vertical | `arrow.up.and.down.righttriangle.up.righttriangle.down` | `SwapVert` |
| Invert Colors (iOS menu list only filters `.image`; the command lives under Adjust) | `circle.lefthalf.filled` | `InvertColors` (Adjust panel) |
| Add Image (submenu) | `photo.badge.plus` | `AddPhotoAlternate` + `AutoMirrored.ArrowRight` |
| From Photos | `photo.on.rectangle` | `PhotoLibrary` |
| From Files | `folder` | `FileOpen` |
| Save (only while unsaved) | `square.and.arrow.down` | `Save` |
| Share (submenu, when the header has no Share) | `square.and.arrow.up` | `IosShare` + `AutoMirrored.ArrowRight` |
| Delete Image… (destructive) | `trash` | `Delete` |

## Share menu

| Row | iOS | Android |
| --- | --- | --- |
| Share (format rows PNG, JPEG, ...) | `photo` | `Image` |
| Share Image (system sheet) | `square.and.arrow.up` | `IosShare` |
| Save to Files | none (system sheet) | `SaveAlt` |

## Banners

Banners use the Senko mark only for "Updated by Senko". The `symbol` column is the leading glyph, the action column the
trailing button.

| Banner | Leading glyph iOS | Leading glyph Android | Action |
| --- | --- | --- | --- |
| Contents · name | `square.stack.3d.up` | `Layers` | Back to image: `arrow.uturn.backward` / `AutoMirrored.ArrowBack` |
| Editing mask · mode | `circle.square` | `FilterCenterFocus` (as Add mask) | Image: `photo` / `Image` |
| Editing Quick Mask | `wand.and.rays` | `AutoFixHigh` (as the Quick Mask action) | Finish selection: `checkmark` / `Check` |
| Editing channel | `rectangle.split.3x1.fill` | `ViewWeek` (as the Channels tool) | Composite / Image: `photo` / `Image` |
| Updated by Senko | Senko mark | Senko mark | Undo: `arrow.uturn.backward` / `AutoMirrored.Undo`; Dismiss update: `xmark` / `Close` |
| Error row (Android, above the canvas) | none (iOS shows an alert) | none | Dismiss: — / `Close` |

## Panels

### Brush

| Control | iOS | Android |
| --- | --- | --- |
| Paint segment | `paintbrush.pointed` | `Brush` |
| Erase segment | `eraser` | `AutoFixOff` |
| Flow, spacing, smoothing, blend (disclosure) | `slider.horizontal.3` | `Tune` + `ExpandMore` / `ExpandLess` |
| Brush blend menu | `chevron.up.chevron.down` (value) | `Layers` |
| Blend row, current mode | `checkmark` | none (text) |
| Color: Custom… | `paintpalette` | `Palette` |
| Fill layer | `drop.fill` | `FormatColorFill` |

### Layers

The phone's Layers panel (and the wide panel's lower section): Blend and Opacity for the active layer, its action chips,
the `+` menu, then the layer tree. Selected row: ember 12% fill and an ember outline, radius 10; thumbnails 40pt / 40dp
on a checkerboard, radius 6.

| Control (test id) | iOS | Android |
| --- | --- | --- |
| Blend mode menu (`images.panel.layers.blend`; a group lists Pass Through first) | value + `chevron.up.chevron.down`; current row `checkmark` | `Layers` + value; current row `Check` |
| Opacity slider (`images.panel.layers.opacity`) | none (slider) | none (slider) |
| Duplicate chip (`images.layers.dup`) | `plus.square.on.square` | `ContentCopy` |
| Add mask / Remove mask chip (`images.layers.mask`) | `circle.square` | `FilterCenterFocus` |
| Group chip (`images.layers.group`; off for the Background) | `folder.badge.plus` | `CreateNewFolder` |
| Delete chip (`images.layers.delete`, destructive) | `trash` | `Delete` |

On wide Android the four actions become an icon-only toolbar at the section's foot (48dp IconButtons, the chip's label
as the TalkBack label, same tags), followed by `+`. iOS keeps the labelled chips on wide (one row, or two by two when the
labels do not fit).

`+` menu (`images.layers.add`, label Add, with an Add tooltip on long press or hover: iOS `plus` in ember, Android `Add`
in primary):

| Row (test id) | iOS | Android |
| --- | --- | --- |
| Image › (`images.addImage`) | `photo.badge.plus` | `AddPhotoAlternate` + `AutoMirrored.ArrowRight` |
| Image › From Photos (`images.addImage.photos` on Android) | `photo.on.rectangle` | `PhotoLibrary` |
| Image › From Files (`images.addImage.files` on Android) | `folder` | `FileOpen` |
| Empty layer (`images.layers.add.layer`, label Add layer) | `square.dashed` | `CheckBoxOutlineBlank` |
| Adjustment › (`images.layers.add.adjustment`) | `slider.horizontal.3` | `Tune` + `AutoMirrored.ArrowRight` |
| Adjustment › Curves (`images.layers.add.curves`) | `point.topleft.down.to.point.bottomright.curvepath` | `AutoMirrored.ShowChart` |
| Adjustment › Levels (`levels`) | `chart.bar` | `BarChart` |
| Adjustment › Hue and saturation (`hueSaturation`) | `paintpalette` | `Palette` |
| Adjustment › Brightness and contrast (`brightnessContrast`) | `sun.max` | `BrightnessMedium` |
| Adjustment › Exposure (`exposure`) | `plusminus.circle` | `Exposure` |
| Adjustment › Vibrance (`vibrance`) | `drop.halffull` | `WaterDrop` |
| Adjustment › Black and white (`blackWhite`) | `circle.lefthalf.filled` | `Contrast` |
| Adjustment › Invert (`invert`) | `circle.righthalf.filled.inverse` | `InvertColors` |
| Group (`images.layers.add.group`, label Add group) | `folder` | `Folder` |

Adjustment rows list only the kinds the engine registry enables.

Layer row (`images.layers.row.<id>`):

| Part (test id) | iOS | Android |
| --- | --- | --- |
| Visibility (`images.layers.eye.<id>`, label Hide / Show *name*) | `eye` / `eye.slash` | `Visibility` / `VisibilityOff` |
| Group disclosure (`images.layers.disclosure.<id>`, label Collapse / Expand) | `chevron.right`, turned 90° when open | `AutoMirrored.KeyboardArrowRight`, turned 90° when open |
| Thumbnail (pixels on a checkerboard) | the layer's image | the layer's image |
| Adjustment layer thumbnail | `slider.horizontal.3` on `raised` | `Tune` on surface variant |
| Name and summary (Pixel · Multiply · 60%); tap selects, tap again renames | text | text |
| Inline rename field (`images.layers.rename`, Layer name) | none | none |
| Locked chip (label Locked) | `lock.fill` | `Lock` (16dp) |
| Drag handle (`images.layers.handle.<id>`; none on the Background) | `line.3.horizontal` | `DragHandle` |
| Drop target: into a group / above / below | ember 2pt outline / ember 2pt line | primary 2dp outline / primary 2dp line |

VoiceOver and TalkBack actions on the row: Rename (selected row), Move Up, Move Down.

Selected layer's extras (on the phone under the rows; on wide at the end of the Properties tab):

| Control | iOS | Android |
| --- | --- | --- |
| Edit adjustment | `slider.horizontal.3` | `Tune` |
| Mask view: Image | `photo` | `Image` |
| Mask view: Mask | `circle.square` | `Gradient` |
| Mask view: Overlay | `square.on.square` | `Opacity` |
| Convert to Smart Object | `square.stack.3d.up` | `Transform` |
| Edit contents | `square.stack.3d.up` | `Edit` |
| Return to image view | `photo` | `Image` |

### History

The History panel (`images.history`): on the phone a sheet from ⋯ › History… (`images.history.sheet` on Android), on
wide the History tab. One row per step, oldest first; tapping a row jumps there. The current step has the selected
style and reads "Current step"; steps after it are dimmed and read "Undone".

| Part (test id) | iOS | Android |
| --- | --- | --- |
| Open (the first row) | `photo` | `Image` |
| A step | a 6pt dot (`circle.fill`) | a 6dp dot |
| A Senko edit | the Senko mark (ember; secondary when undone) | `R.drawable.senko_mark` (45% when undone) |
| Sheet Done (`images.history.done`) | `checkmark` + Done | `Check` + Done |

### Text

| Control | iOS | Android |
| --- | --- | --- |
| Apply | `checkmark` | `Check` |
| Color: Custom… | `paintpalette` | `Palette` |

### Select

| Control | iOS | Android |
| --- | --- | --- |
| All | `checkmark.rectangle` | `SelectAll` |
| None | `xmark.rectangle` | `Deselect` |
| Invert selection | `rectangle.inset.filled` | `FlipToBack` |

### Channels

| Control | iOS | Android |
| --- | --- | --- |
| Composite / Image row | `photo` | `ViewWeek` |
| Color channel row | `rectangle.split.3x1` | `Tonality` |
| Alpha channel row | `circle.dotted` | `Tonality` |
| Visible / hidden | `eye` / `eye.slash` | `Visibility` / `VisibilityOff` |
| New alpha channel | `plus` | `Add` |
| Quick Mask | `wand.and.rays` | `AutoFixHigh` (finishing: `Check`) |

### Paths and Transform

| Control | iOS | Android |
| --- | --- | --- |
| New work path | `plus` | `Add` |
| Anchor at center | `plus.viewfinder` | `MyLocation` |
| Open / Close contour | `point.topleft.down.to.point.bottomright.curvepath` / `point.topleft.down.to.point.bottomright.filled.curvepath` | `Timeline` |
| Anchor row | none | `RadioButtonUnchecked` |
| Save path | `square.and.arrow.down` | `Save` |
| Move anchor | `arrow.up.and.down.and.arrow.left.and.right` | `OpenWith` |
| Corner | `chevron.up` | `Crop` |
| Smooth | `point.topleft.down.curvedto.point.bottomright.up` | `Gesture` |
| Insert after | `plus.circle` | `AddCircleOutline` |
| Delete anchor | `trash` | `Delete` |
| Make selection | `rectangle.dashed` | `HighlightAlt` |
| Fill path | `drop.fill` | `FormatColorFill` |
| Stroke path | `scribble` | `Gesture` |
| Create shape layer | `square.on.circle` | `Category` |
| Target menu | none (menu label) | `ArrowDropDown` |
| Transform Reset | `arrow.counterclockwise` | `RestartAlt` |
| Transform Apply | `checkmark` | `Check` |

## Command forms (Adjust, Effects, More)

| Control | iOS | Android |
| --- | --- | --- |
| Command row (tools list) | chevron `chevron.right`, search `magnifyingglass` | none |
| Advanced (disclosure) | `slider.horizontal.3` | `Tune` + `ExpandMore` / `ExpandLess` |
| Cancel (the panel's header; icon + label on iOS, icon only with a spoken label on Android) | `xmark` | `Close` |
| Apply (same) | `checkmark` | `Check` |
| Choice parameter | picker | `ArrowDropDown` |
| Edit adjustment (layer) | `slider.horizontal.3` | `Tune` |
| Curves: channel menu, control point menu | picker | `ArrowDropDown` |
| Curves: Add point / Remove point | `plus` / `minus` | `Add` / `Remove` |
| Curves: Reset channel | `arrow.counterclockwise` | `RestartAlt` |

## Image Size sheet and Rename

| Control | iOS | Android |
| --- | --- | --- |
| Keep proportions | `lock` / `lock.open` | `Lock` / `LockOpen` |
| Cancel | `xmark` | `Close` |
| Apply | `checkmark` | `Check` |
| Rename: Rename | none (sheet confirm) | `Check` |
| Rename: Cancel | none | `Close` |
| Delete confirm: Delete / Cancel | none (system alert) | `Delete` / `Close` |

## Canvas

The floating canvas toolbar (`images.canvas.tools`, accessibility label Canvas Tools; Android `ImagesCanvasTools.kt`, iOS
`UI/ImagesCanvasTools.swift`) sits over the canvas: `surface` fill, `line` stroke, radius 12. Its options follow the
selected tool. Menu rows swap their glyph for `checkmark` (`Check`) when current.

### Toolbar options

| Control (test id `images.canvas.tool.<id>`) | iOS | Android |
| --- | --- | --- |
| Zoom out (`images.zoom.out`) | `minus` | `Remove` |
| Zoom in (`images.zoom.in`) | `plus` | `Add` |
| Zoom ▾ menu (`zoom`; percent label) | label + `chevron.down` | label + `ArrowDropDown` |
| Zoom: Fit to screen (`images.zoom.fit`) | `arrow.down.right.and.arrow.up.left` | `FitScreen` |
| Zoom: 50% (`images.zoom.50`) | `minus.magnifyingglass` | `ZoomOut` |
| Zoom: 100% (`images.zoom.100`) | `1.magnifyingglass` | `Search` |
| Zoom: 200% and up (`images.zoom.200`) | `plus.magnifyingglass` | `ZoomIn` |
| Selection shape ▾ (`shape`): Rectangle (`rect`) | `rectangle.dashed` | `CropSquare` |
| Selection shape: Ellipse (`ellipse`) | `circle.dashed` | `PanoramaFishEye` |
| Selection mode ▾ (`mode`): New (`replace`) | `square` | `CheckBoxOutlineBlank` |
| Selection mode: Add (`add`) | `plus.square` | `AddBox` |
| Selection mode: Subtract (`subtract`) | `minus.square` | `IndeterminateCheckBox` |
| Auto-Select toggle (`autoSelect`) | `cursorarrow.rays` | `AdsClick` |
| Snap toggle (`snap`) | `align.horizontal.center` | `AlignHorizontalCenter` |
| Brush / Erase readout (`brush`, shows size and opacity) | `paintbrush.pointed` / `eraser` | `Brush` / `AutoFixOff` |
| Crop aspect ▾ (`images.crop.aspect`; size readout `images.crop.size`) | the current preset's glyph, `crop` for Free | the current preset's glyph, `CropFree` for Free |
| Eyedropper cancel pill (`images.eyedropper.cancel`) | `eyedropper` + Tap a color + `xmark` | `Colorize` + Tap a color + `Close` |

Crop aspect presets (`images.crop.aspect.<key>`, same keys on both platforms):

| Preset | iOS | Android |
| --- | --- | --- |
| Free (`free`) | `crop` | `CropFree` |
| Original (`original`) | `photo` | `CropOriginal` |
| 1:1 (`1x1`) | `square` | `CropSquare` |
| 4:3 (`4x3`) | `rectangle.ratio.4.to.3` | `Crop54` |
| 3:2 (`3x2`) | `rectangle.landscape` | `Crop32` |
| 16:9 (`16x9`) | `rectangle.ratio.16.to.9` | `Crop169` |

### Eyedropper

| Control | iOS | Android |
| --- | --- | --- |
| Eyedropper button in the color row (`images.eyedropper`; ember 12% fill while armed) | `eyedropper` | `Colorize` |

### Move bar (`images.move.bar`)

| Control | iOS | Android |
| --- | --- | --- |
| Layer kind beside the name (`images.move.layer`) | the kind glyph (`square.on.circle` shape, `drop.fill` fill, ...) | `Image` pixels, `FilterCenterFocus` masks, `Tonality` otherwise |
| Locked hint (`images.move.locked`) | `lock` | `Lock` (14dp) |
| Ask Senko (`images.move.ask`, label Ask Senko) | Senko mark in ember, 44pt target | `senko_mark` in ember, 48dp |
| Layer actions ⋯ (`images.move.actions`) | `ellipsis.circle` | `MoreHoriz` |
| Position & size… (`images.move.position`) | `slider.horizontal.below.rectangle` | `Straighten` |
| Flip Horizontal (`images.move.flipH`) | `flip.horizontal` | `Flip` |
| Flip Vertical (`images.move.flipV`) | `arrow.up.and.down.square` | `SwapVert` |
| Rotate 90° (`images.move.rotate90`) | `rectangle.portrait.rotate` | `Rotate90DegreesCw` |
| Edit contents, smart objects (`images.move.contents`) | `rectangle.on.rectangle` | `AutoMirrored.OpenInNew` |
| Cancel Transform ✕ (`images.move.cancel`) | `xmark` | `Close` |
| Apply Transform ✓ (`images.move.commit`) | `checkmark` | `Check` |

Position & size sheet: target menu (`images.move.position.target`) `ArrowDropDown` on Android, none on iOS (a picker); Keep
proportions (`images.move.position.lock`) `lock` / `lock.open` on iOS, `Lock` / `LockOpen` on Android; Cancel
(`images.move.position.cancel`) `xmark` / `Close`; Apply (`images.move.position.apply`) `checkmark` / `Check`. The X, Y,
Width, Height and Angle fields have no glyph.

### Crop bar (`images.crop.bar`)

| Control | iOS | Android |
| --- | --- | --- |
| Straighten slider (`images.crop.straighten`) | `angle` | `RotateRight` (20dp, ember) |
| Cancel Crop ✕ (`images.crop.cancel`) | `xmark` | `Close` |
| Apply Crop ✓ (`images.crop.apply`) | `checkmark` | `Check` |

### Canvas context menu (long press; `images.menu.<action>`)

| Row | iOS | Android |
| --- | --- | --- |
| Cut (`cut`) | `scissors` | `ContentCut` |
| Copy (`copy`) | `doc.on.doc` | `ContentCopy` |
| Paste (`paste`) | `doc.on.clipboard` | `ContentPaste` |
| Duplicate (`duplicate`) | `plus.square.on.square` | `ControlPointDuplicate` |
| Delete (`delete`, destructive) | `trash` | `Delete` |
| Arrange (`arrange` submenu) | `square.3.layers.3d` | `Layers` + `AutoMirrored.KeyboardArrowRight` |
| Bring to Front (`bringToFront`) | `square.3.layers.3d.top.filled` | `FlipToFront` |
| Bring Forward (`bringForward`) | `square.2.layers.3d.top.filled` | `ArrowUpward` |
| Send Backward (`sendBackward`) | `square.2.layers.3d.bottom.filled` | `ArrowDownward` |
| Send to Back (`sendToBack`) | `square.3.layers.3d.bottom.filled` | `FlipToBack` |
| Edit contents (`editContents`, smart objects) | `rectangle.on.rectangle` | `AutoMirrored.OpenInNew` |
| Ask Senko (`askSenko`, its own last section) | Senko mark (`SenkoMarkIcon.uiImage`) | `senko_mark` in ember |

### Live preview

| Control | iOS | Android |
| --- | --- | --- |
| Preview toggle in a command form (`images.panel.preview`) | `eye` | `Visibility` |

## Wide layout and tabletop

Wide (iPad, an unfolded Duo or Fold, landscape tablets): a tool rail on the leading edge, the canvas, and a right panel
with Properties | History over the always-open Layers section.

| Control (test id) | iOS | Android |
| --- | --- | --- |
| Rail tool tiles (`images.tool.<id>`) | the tools table's glyphs, Layers omitted, Erase added | same |
| Foreground colour chip (`images.colors.fg`, label Foreground color, hint Choose a color) | a 34pt swatch, radius 6, in a 44pt target | a 36dp swatch, radius 6, in a 48dp target |
| Background colour chip (`images.colors.bg`, label Background color) | same, down and to the right | same |
| Swap colors (`images.colors.swap`) | `arrow.left.arrow.right` | `SwapHoriz` |
| Colour sheet (`images.colors.picker`): Done (`images.colors.picker.done`) | `checkmark` + Done | `Check` + Done |
| Properties tab (`images.panel.tab.properties`) | `slider.horizontal.3` + Properties | `Tune` + Properties |
| History tab (`images.panel.tab.history`) | `clock.arrow.circlepath` + History | `History` + History |

Tabs: selected = ember text on a 12% ember fill with a 35% ember outline, radius 10, in a `raised` track of radius 12.

Tabletop (a half-open fold, hinge horizontal): no new controls. The canvas and title row take the upright half; the
panel and the tool strip take the flat half, with a hairline at the crease (`images.tabletop.flat` on Android). The
strip steps aside while the soft keyboard is up for a field in the panel.

## Ask Senko panel

Ask Senko is the shared `EditorChatPanel` with the id prefix `images.ask`: a sheet over the tool area on phones, a side
panel on wide windows, and the flat half on a half-open fold. Its ids after the prefix are the shared list in
`src/shared/editor/chat-panel-ids.json`, and its glyphs are the kit's. How it works is in [ask-senko.md](ask-senko.md).

| Control (test id) | iOS | Android |
| --- | --- | --- |
| Header model and size toggle (`images.ask.model`, `.expand`, `.collapse`) | kit glyphs | kit glyphs |
| Close (`images.ask.close`, label Close) | `xmark.circle.fill` | `Close` |
| Context line, the active layer (`images.ask.context`) | Senko mark in ember | `senko_mark` in ember |
| Selection chip (`images.ask.chip`; Selection · W × H px) | `rectangle.dashed` | `HighlightAlt` |
| Remove the chip (`images.ask.chip.remove`, label Remove Selection) | `xmark.circle.fill` | `Close` |
| Transcript, with a status while a request runs (`images.ask.transcript`) | spinner | spinner |
| Updated by Senko (`images.ask.updated`, secondary caption) | none (the header has the mark) | none |
| Undo (`images.ask.undo`; off with The image changed since, so Undo is off., `images.ask.undoOff`) | `arrow.uturn.backward` + Undo | `AutoMirrored.Undo` + Undo |
| Open AI Settings (`images.ask.settings`) | `gearshape` | `Settings` |
| Field (`images.ask.field`, Ask Senko about this image…) | none | none |
| Send / Stop (`images.ask.send` / `images.ask.stop`) | `arrow.up.circle.fill` / `stop.circle.fill` (ember) | `ArrowUpward` / `Stop` (ember) |

Layers that Ask adds are named Senko picture (a new picture) and Senko fill (a selection fill). They are ordinary rows
with no glyph of their own. The History step is "Senko edit", shown with the Senko mark.

## Library (project list, still on the pre-Office chrome)

| Control | iOS | Android |
| --- | --- | --- |
| Add (new / import) | `plus` | `Add` |
| New Image | `photo.badge.plus` | `AddPhotoAlternate` |
| Import from Photos… | `photo.on.rectangle` | `PhotoLibrary` |
| Import from Files… | `folder` | `FileOpen` |
| Row thumbnail | `photo.fill` | `Image` |
| Rename | `pencil` | `Edit` |
| Export PNG / Share | `square.and.arrow.up` | none |
| Delete | `trash` | `Delete` |
| Empty state | `photo.on.rectangle` | `PhotoLibrary` |
| New image sizes | `rectangle`, `rectangle.portrait`, `square`, `slider.horizontal.3` | `Crop169`, `CropPortrait`, `CropSquare`, `Tune` |
| Close (iOS sheet) | `xmark` | none |

## Known gaps

- The library screens on both platforms still have text-only confirm buttons (Android: Create, Confirm Rename,
  Confirm Delete); they belong to a later pass. The editor's error row Dismiss now has `Close`.
- iOS text-only buttons still open (P3 tour, 2026-10-19): the library's empty-state New Image, the New image sheet's
  Cancel / Create, the share sheet's Done, the library Rename sheet's Save / Cancel, and the agent card's Open Image
  (`Agent/ImagesProjectCard.swift`). System alerts (Delete Image?, OK) are exempt. The editor itself has none.
- The Android canvas menu's `icon(ASK_SENKO)` returns `OpenInNew` only as the exhaustive fallback. The row draws the Senko
  mark.
