package com.usesenko.app.ui.style

import com.usesenko.app.ui.components.SenkoPreviewTitle
import com.usesenko.app.ui.components.SenkoDocumentHeading
import com.usesenko.app.ui.components.SenkoEditorApp
import com.usesenko.app.ui.components.SenkoNavigationPicker
import com.usesenko.app.ui.components.SenkoNavigationBar
import androidx.compose.material.icons.outlined.ArrowDownward
import androidx.compose.material.icons.outlined.ArrowUpward
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import com.usesenko.app.ui.components.SenkoCircleTone
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.outlined.PlayArrow
import com.usesenko.app.ui.components.SenkoFitText
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.border
import androidx.compose.foundation.background
import androidx.compose.runtime.mutableDoubleStateOf
import com.usesenko.app.ui.components.SenkoAdjustDialReadout
import com.usesenko.app.ui.components.SenkoAdjustRulerForm
import com.usesenko.app.ui.components.SenkoAdjustRuler
import com.usesenko.app.ui.components.SenkoAskButton
import com.usesenko.app.ui.components.SenkoEditorHeader
import com.usesenko.app.ui.components.SenkoEditorTitle
import com.usesenko.app.ui.components.SenkoFindBar
import com.usesenko.app.ui.components.SenkoKeyboardBar
import com.usesenko.app.ui.components.SenkoMenuField
import com.usesenko.app.ui.components.SenkoMenuToolButton
import com.usesenko.app.ui.components.SenkoPanelHeader
import com.usesenko.app.ui.components.SenkoPanelTabs
import com.usesenko.app.ui.components.SenkoStackedToolButton
import com.usesenko.app.ui.components.SenkoToolButton
import com.usesenko.app.ui.components.SenkoToolRow
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.FormatBold
import androidx.compose.material.icons.outlined.FormatItalic
import androidx.compose.material.icons.outlined.FormatUnderlined
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.AutoFixOff
import androidx.compose.material.icons.outlined.Brush
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material.icons.outlined.Star
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoBadge
import com.usesenko.app.ui.components.SenkoBanner
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoChoiceRow
import com.usesenko.app.ui.components.SenkoMenuButton
import com.usesenko.app.ui.components.SenkoCheckbox
import com.usesenko.app.ui.components.SenkoChipRole
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoDialogCard
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoMark
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuCheck
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTrailing
import com.usesenko.app.ui.components.SenkoModeControl
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.SenkoPassingNoteState
import com.usesenko.app.ui.components.SenkoProgressBar
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.components.SenkoSegmented
import com.usesenko.app.ui.components.SenkoSheetScaffold
import com.usesenko.app.ui.components.SenkoSliderRow
import com.usesenko.app.ui.components.SenkoFootnote
import com.usesenko.app.ui.components.SenkoSectionLabel
import com.usesenko.app.ui.components.SenkoSheetHeader
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoTone
import com.usesenko.app.ui.components.SuiteMode
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.components.SenkoMenuTone

/**
 * One section per component, in [StyleGalleryContent.componentNames] order. Pressed is not shown anywhere: a
 * pressed look needs a live touch, so it is left out rather than faked.
 */
/** The gallery's own interactive state, one per screen. */
internal class GalleryState {
    var chipOn by mutableStateOf(true)
    var mode by mutableStateOf("a")
    var segment by mutableStateOf("one")
    var slider by mutableFloatStateOf(0.4f)
    var centred by mutableFloatStateOf(-6.5f)
    var adjust by mutableDoubleStateOf(24.0)
    var sharpen by mutableDoubleStateOf(40.0)
    var text by mutableStateOf("Trip planner")
    var search by mutableStateOf("")
    var find by mutableStateOf(androidx.compose.ui.text.input.TextFieldValue("needle"))
    var choice by mutableStateOf(1)
    var checkboxOn by mutableStateOf(true)
    var menuOpen by mutableStateOf(false)
    var galleryToggle by mutableStateOf(true)
    var sheetOpen by mutableStateOf(false)
    var dialogOpen by mutableStateOf(false)
    val note = SenkoPassingNoteState()
}

private fun section(name: String, body: @Composable GalleryState.() -> Unit): Pair<String, @Composable GalleryState.() -> Unit> = name to body

private val none = {}

/**
 * One section per component, keyed by component name in display order. The screen draws exactly these, so the
 * list the test checks is the list that is rendered. Pressed is not shown anywhere: a pressed look needs a live
 * touch, so it is left out rather than faked.
 */
internal val componentSections: Map<String, @Composable GalleryState.() -> Unit> = listOf(
    section("SenkoActionButton") {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
            State("Primary, secondary, destructive") {
                Wrap {
                    SenkoActionButton("Add", Icons.Outlined.Add, none)
                    SenkoActionButton("Share", Icons.Outlined.Share, none, kind = SenkoActionKind.Secondary)
                    SenkoActionButton("Delete", Icons.Outlined.Delete, none, kind = SenkoActionKind.Destructive)
                }
            }
            State("Compact") {
                Wrap {
                    SenkoActionButton("Add", Icons.Outlined.Add, none, size = SenkoActionSize.Compact)
                    SenkoActionButton("Share", Icons.Outlined.Share, none, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                    SenkoActionButton("Delete", Icons.Outlined.Delete, none, kind = SenkoActionKind.Destructive, size = SenkoActionSize.Compact)
                }
            }
            State("Compact, ember body label (emberLabel, bodyLabel)") {
                SenkoActionButton("Media", Icons.Outlined.Add, none, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                    emberIcon = true, emberLabel = true, bodyLabel = true)
            }
            State("Disabled") {
                Wrap {
                    SenkoActionButton("Add", Icons.Outlined.Add, none, enabled = false)
                    SenkoActionButton("Share", Icons.Outlined.Share, none, kind = SenkoActionKind.Secondary, enabled = false)
                    SenkoActionButton("Delete", Icons.Outlined.Delete, none, kind = SenkoActionKind.Destructive, enabled = false)
                }
            }
            State("Loading") {
                Wrap {
                    SenkoActionButton("Add", Icons.Outlined.Add, none, loading = true)
                    SenkoActionButton("Share", Icons.Outlined.Share, none, kind = SenkoActionKind.Secondary, loading = true)
                    SenkoActionButton("Delete", Icons.Outlined.Delete, none, kind = SenkoActionKind.Destructive, loading = true)
                }
            }
            State("Full width") {
                SenkoActionButton("Save", Icons.Outlined.Check, none, fillWidth = true, modifier = Modifier.fillMaxWidth())
            }
            State("Spoken action (onClickLabel)") {
                SenkoActionButton("Problems 3", Icons.Outlined.Info, none, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                    onClickLabel = "Opens Problems")
            }
            State("Wrapped forward label") {
                SenkoActionButton("Find the plan that suits the way you work", Icons.AutoMirrored.Outlined.ArrowForward,
                    none, modifier = Modifier.widthIn(max = SenkoControl.hitArea * 4),
                    arrangement = com.usesenko.app.ui.components.SenkoActionArrangement.Forward, fullWidth = false)
            }
            State("Forward") {
                SenkoActionButton("Next", Icons.AutoMirrored.Outlined.ArrowForward, none, modifier = Modifier.fillMaxWidth(),
                    arrangement = com.usesenko.app.ui.components.SenkoActionArrangement.Forward)
            }
        }
    },
    section("SenkoCircleButton") {
        Wrap {
            State("Normal") { SenkoCircleButton(Icons.Outlined.Share, "Share", none) }
            State("Disabled") { SenkoCircleButton(Icons.Outlined.Share, "Share", none, enabled = false) }
            State("Filled (Play)") { SenkoCircleButton(Icons.Outlined.PlayArrow, "Play", none, filled = true, glyphSize = SenkoIconSize.large) }
            State("Filled, disabled") { SenkoCircleButton(Icons.Outlined.PlayArrow, "Play", none, enabled = false, filled = true, glyphSize = SenkoIconSize.large) }
            State("Filled, progress ring") { SenkoCircleButton(Icons.Filled.Stop, "Cancel preview", none, filled = true, progress = 0.6f) }
        }
    },
    section("SenkoCloseButton") {
        Wrap {
            State("Normal") { SenkoCloseButton(none) }
            State("Disabled") { SenkoCloseButton(none, enabled = false) }
        }
    },
    section("SenkoIconButton") {
        Wrap {
            State("Normal") { SenkoIconButton(Icons.Outlined.Star, "Star", none) }
            State("Selected") { SenkoIconButton(Icons.Outlined.Star, "Star", none, selected = true, selectedIcon = Icons.Filled.Star) }
            State("Disabled") { SenkoIconButton(Icons.Outlined.Star, "Star", none, enabled = false) }
            State("Tone: ember") { SenkoIconButton(Icons.AutoMirrored.Outlined.Undo, "Undo", none, selected = null, tone = SenkoIconTone.Ember) }
            State("Tone: muted") { SenkoIconButton(Icons.Outlined.Star, "Star", none, selected = null, tone = SenkoIconTone.Muted) }
            State("Tone: error") { SenkoIconButton(Icons.Outlined.Delete, "Delete", none, selected = null, tone = SenkoIconTone.Error) }
            State("Tone: ember, disabled") { SenkoIconButton(Icons.AutoMirrored.Outlined.Undo, "Undo", none, selected = null, enabled = false, tone = SenkoIconTone.Ember) }
            State("Toggle (tap)") {
                SenkoIconButton(Icons.Outlined.Star, "Ripple", { chipOn = !chipOn }, selected = chipOn, toggle = true,
                    tone = if (chipOn) SenkoIconTone.Ember else SenkoIconTone.Ink)
            }
        }
    },
    section("SenkoChip") {
        Wrap {
            State("Normal") { SenkoChip("Photos", Icons.Outlined.Star, selected = false, onClick = none) }
            State("Selected") { SenkoChip("Photos", Icons.Outlined.Star, selected = true, onClick = none) }
            State("Compact shortcuts beside a circular action") {
                Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s6), verticalAlignment = Alignment.CenterVertically) {
                    SenkoChip("Add an event", Icons.Outlined.Add, null, none, Modifier.weight(1f, fill = false), compactIcon = true)
                    SenkoCircleButton(Icons.Outlined.Add, "Explore tasks", none, tone = SenkoCircleTone.Ember)
                }
            }
            State("Wrapped compact shortcut") {
                SenkoChip("Organize the files from last week", Icons.Outlined.Folder, null, none,
                    Modifier.widthIn(max = SenkoControl.hitArea * 4), compactIcon = true)
            }
            State("Tap to toggle") { SenkoChip("Videos", Icons.Outlined.Info, selected = chipOn, onClick = { chipOn = !chipOn }) }
            State("Action, disabled; ember icon") {
                Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                    SenkoChip("Split", Icons.Outlined.Info, selected = null, onClick = {}, enabled = false)
                    SenkoChip("Ask Senko", Icons.Outlined.Info, selected = null, onClick = {}, emberIcon = true)
                }
            }
            State("Leading content, chevron") {
                SenkoChip("Layer 1", null, selected = chipOn, onClick = { chipOn = !chipOn }, trailing = Icons.Outlined.KeyboardArrowDown,
                    leading = { Box(Modifier.size(24.dp).background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(SenkoRadius.xs))) })
            }
            State("Switch role (on, off)") {
                Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                    SenkoChip("Snap", Icons.Outlined.Info, selected = chipOn, onClick = { chipOn = !chipOn }, role = SenkoChipRole.Switch)
                    SenkoChip("Auto-Select", Icons.Outlined.Info, selected = false, onClick = {}, role = SenkoChipRole.Switch)
                }
            }
            State("Radio role") {
                Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                    SenkoChip("Rectangle", Icons.Outlined.Star, selected = true, onClick = {}, showsLabel = false, role = SenkoChipRole.Radio)
                    SenkoChip("Ellipse", Icons.Outlined.Info, selected = false, onClick = {}, showsLabel = false, role = SenkoChipRole.Radio)
                }
            }
            State("Action, trailing ✕") {
                SenkoChip("Tap a color", Icons.Outlined.Info, selected = null, onClick = {}, trailing = Icons.Outlined.Close)
            }
            State("Status form (status)") {
                Wrap {
                    SenkoChip("Pyright · Ready", Icons.Outlined.Info, selected = null, onClick = {}, status = true)
                    SenkoChip("Pyright · Ready", Icons.Outlined.Info, selected = null, onClick = {}, status = true, showsLabel = false)
                }
            }
            State("One line, narrow (singleLine)") {
                Box(Modifier.width(140.dp)) {
                    SenkoChip("Split the clip here", Icons.Outlined.Info, selected = null, onClick = {}, singleLine = true)
                }
            }
        }
    },
    section("SenkoModeControl") {
        SenkoModeControl(
            modes = listOf(
                SuiteMode("a", "Edit", Icons.Outlined.Add), SuiteMode("b", "Review", Icons.Outlined.Check),
                SuiteMode("c", "Share", Icons.Outlined.Share),
            ),
            selection = mode, onSelect = { mode = it },
        )
    },
    section("SenkoSegmented") {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
            State("Text") { SenkoSegmented(listOf("one" to "Day", "two" to "Week", "three" to "Month"), segment, { segment = it }) }
            State("With icons") {
                SenkoSegmented(listOf("one" to "Paint", "two" to "Erase"), if (segment == "two") "two" else "one", { segment = it },
                    optionIcon = { if (it == "one") Icons.Outlined.Brush else Icons.Outlined.AutoFixOff })
            }
        }
    },
    section("SenkoMenu") {
        Box {
            SenkoActionButton("Open menu", Icons.Outlined.Info, { menuOpen = true }, kind = SenkoActionKind.Secondary)
            // A canvas menu at a press point passes placement = SenkoMenuPlacement.InsideMargin (Material's order).
            SenkoMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                SenkoMenuItem("Rename", { menuOpen = false }, icon = Icons.Outlined.Edit)
                SenkoMenuItem("Duplicate", { menuOpen = false }, icon = Icons.Outlined.ContentCopy)
                SenkoMenuItem("Move", { menuOpen = false }, icon = Icons.Outlined.Folder, trailing = SenkoMenuTrailing.Submenu)
                SenkoMenuDivider()
                SenkoMenuItem("Delete", { menuOpen = false }, icon = Icons.Outlined.Delete, tone = SenkoMenuTone.Destructive)
            }
        }
        State("Menu button form (SenkoMenuButton)") {
            SenkoMenuButton("Blend · Normal", Icons.Outlined.Info) { close ->
                listOf("Normal", "Multiply", "Screen").forEach { item -> SenkoMenuItem(item, close, selected = item == "Normal") }
            }
        }
        // The rows drawn in place (in a menu they sit on the menu's fill, 18 corners, line edge, menu shadow).
        State("SenkoMenuItem: icon and label · disabled · tones (destructive, Senko, Senko mark)") {
            Column {
                SenkoMenuItem("Rename", {}, icon = Icons.Outlined.Edit)
                SenkoMenuItem("Redo", {}, icon = Icons.Outlined.Info, enabled = false)
                SenkoMenuItem("Delete", {}, icon = Icons.Outlined.Delete, tone = SenkoMenuTone.Destructive)
                SenkoMenuItem("Ask Senko", {}, tone = SenkoMenuTone.Senko)
                SenkoMenuItem("Ask Senko (mark, ink label)", {}, senkoMark = true)
            }
        }
        State("SenkoMenuItem: disabled rows are neutral in every tone") {
            Column {
                SenkoMenuItem("Delete", {}, icon = Icons.Outlined.Delete, tone = SenkoMenuTone.Destructive, enabled = false)
                SenkoMenuItem("Ask Senko", {}, tone = SenkoMenuTone.Senko, enabled = false)
                SenkoMenuItem("Ask Senko (mark)", {}, senkoMark = true, enabled = false)
            }
        }
        State("SenkoMenuItem: choices (check leading, trailing, highlight)") {
            Column {
                SenkoMenuItem("Name", {}, selected = true)
                SenkoMenuItem("Date modified", {}, selected = false)
                SenkoMenuItem("Helvetica", {}, selected = true, check = SenkoMenuCheck.Trailing)
                SenkoMenuItem("Bold", {}, icon = Icons.Outlined.Check, selected = true, check = SenkoMenuCheck.Highlight)
            }
        }
        State("SenkoMenuItem: submenu · check box · switch · value · detail") {
            Column {
                SenkoMenuItem("Arrange", {}, icon = Icons.Outlined.Folder, trailing = SenkoMenuTrailing.Submenu)
                SenkoMenuItem("Gridlines", { galleryToggle = !galleryToggle }, trailing = SenkoMenuTrailing.Checkbox(galleryToggle))
                SenkoMenuItem("Fast mode", { galleryToggle = !galleryToggle }, icon = Icons.Outlined.Info,
                    trailing = SenkoMenuTrailing.Switch(galleryToggle) { galleryToggle = it })
                SenkoMenuItem("Currency", {}, value = "$1,234.50", labelMinWidth = SenkoSpace.s32 * 3)
                SenkoMenuItem("Choose image", {}, icon = Icons.Outlined.Folder, detail = "Cropped to a square")
            }
        }
    },
    section("SenkoSliderRow") {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
            State("Normal") { SenkoSliderRow("Brightness", slider, { slider = it }, 0f..1f, valueText = "${(slider * 100).toInt()}%") }
            State("Disabled") { SenkoSliderRow("Brightness", 0.3f, {}, 0f..1f, valueText = "30%", enabled = false) }
            State("Bare, tabular value") { SenkoSliderRow("Opacity", slider, { slider = it }, 0f..1f, "${(slider * 100).toInt()}%", showsLabel = false, monospacedDigits = true) }
            State("Larger rows' label") { SenkoSliderRow("Shadows", slider, { slider = it }, 0f..1f, "${(slider * 255).toInt()}", monospacedDigits = true, labelStyle = SenkoType.headlinePlain) }
            State("Centred on 0") { SenkoSliderRow("Straighten", centred, { centred = it }, -45f..45f, "%.1f°".format(centred), origin = 0f) }
            State("Fill from the centre (fillFrom)") {
                SenkoSliderRow("Pan", centred, { centred = it }, -45f..45f, "${centred.toInt()}", fillFrom = 0f)
            }
            State("Value field") {
                SenkoSliderRow("Volume", slider, { slider = it }, 0f..1f, "${(slider * 100).toInt()}%",
                    valueField = { Text("${(slider * 100).toInt()} %", style = SenkoType.body) })
            }
        }
    },
    section("SenkoFitText") {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
            State("Fits (wide)") { SenkoFitText("00:01:12:05", SenkoType.footnote, MaterialTheme.colorScheme.primary) }
            State("Shrinks to its 9 sp floor (narrow)") {
                Box(Modifier.width(48.dp)) { SenkoFitText("00:01:12:05", SenkoType.footnote, MaterialTheme.colorScheme.primary) }
            }
        }
    },
    section("SenkoAdjustRuler") {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
            State("Ruler, two-sided") {
                SenkoAdjustRuler("Exposure", adjust, -100.0..100.0, "${adjust.toInt()}", onDrag = { adjust = it }, onDragEnd = {}, onSet = { adjust = it }, origin = 0.0)
            }
            State("Slim") {
                SenkoAdjustRuler("Sharpen", sharpen, 0.0..100.0, "${sharpen.toInt()}", onDrag = { sharpen = it }, onDragEnd = {}, onSet = { sharpen = it },
                    form = SenkoAdjustRulerForm.Slim)
            }
            State("Dial readout, a long value") {
                Box(Modifier.size(44.dp).border(SenkoBorder.strong, MaterialTheme.colorScheme.primary, CircleShape), contentAlignment = Alignment.Center) {
                    SenkoAdjustDialReadout("−100", MaterialTheme.colorScheme.primary)
                }
            }
        }
    },
    section("SenkoField") {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
            State("Filled") { SenkoField("Name", text, { text = it }, placeholder = "Name") }
            State("Empty") { SenkoField("Name", "", {}, placeholder = "Name your project") }
            State("Error") { SenkoField("Name", "", {}, placeholder = "Name your project", isError = true, supportingText = "A name is required") }
            State("Disabled") { SenkoField("Name", "Senko", {}, enabled = false) }
            State("Inline, no label") { SenkoField("Layer name", "Background", {}, showsLabel = false) }
        }
    },
    section("SenkoSearchField") {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
            State("Text") { SenkoSearchField(search, { search = it }, "Search") }
            State("TextFieldValue form, no glyph (Code's find)") { SenkoSearchField(find, { find = it }, "Find", icon = null) }
        }
    },
    section("SenkoSheetHeader") {
        Column {
            SenkoNavigationBar(title = { Text("Files") }, insetTop = false, navigationIcon = { SenkoCloseButton(none) }) {
                SenkoCircleButton(Icons.Outlined.Share, "Share", none)
                SenkoCircleButton(Icons.Outlined.Add, "Add", none)
            }
            SenkoNavigationBar(title = { SenkoNavigationPicker(none) { Text("Choose model") } }, insetTop = false,
                navigationIcon = { SenkoCloseButton(none) })
            SenkoPreviewTitle("Launch list", local = true)
            SenkoPreviewTitle("studio.example", local = false)
            SenkoSheetHeader({ Text("New image") }, leading = { SenkoCloseButton(none) },
                trailing = { SenkoActionButton("Create", Icons.Outlined.Add, none, SenkoActionKind.Primary, SenkoActionSize.Compact) })
            SenkoSectionLabel("Size")
            SenkoFootnote("Width and height in pixels.")
        }
    },
    section("SenkoSheetScaffold") {
        SenkoActionButton("Open sheet", Icons.Outlined.Info, { sheetOpen = true }, kind = SenkoActionKind.Secondary)
    },
    section("SenkoDialog") {
        SenkoActionButton("Open dialog", Icons.Outlined.Info, { dialogOpen = true }, kind = SenkoActionKind.Secondary)
    },
    section("SenkoDialogCard") {
        // The dialog's card in place, without a window (a caller that places the window itself).
        SenkoDialogCard(
            "Delete this file?", "It moves to Recently Deleted.",
            listOf(
                SenkoDialogAction("Cancel", Icons.Outlined.Info, SenkoActionKind.Secondary) {},
                SenkoDialogAction("Delete", Icons.Outlined.Delete, SenkoActionKind.Destructive) {},
            ),
        )
    },
    section("SenkoEmptyState") {
        Box(Modifier.fillMaxWidth().height(SenkoSpace.s32 * 8 * LocalDensity.current.fontScale).senkoCard()) {
            SenkoEmptyState("Nothing here yet", "Add a file and it shows up here.", Icons.Outlined.Search) {
                SenkoActionButton("Add", Icons.Outlined.Add, none)
            }
        }
    },
    section("SenkoSectionEmpty") {
        Box(Modifier.fillMaxWidth().senkoCard()) {
            SenkoSectionEmpty("No results", message = "Try a different word.", icon = Icons.Outlined.Search) {
                SenkoActionButton("Clear", Icons.Outlined.Delete, none, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
            }
        }
    },
    section("SenkoSpinner") {
        Wrap {
            State("Regular") { SenkoSpinner() }
            State("Small") { SenkoSpinner(size = SenkoControl.Spinner.small) }
        }
    },
    section("SenkoProgressBar") {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
            State("0 percent") { SenkoProgressBar({ 0f }) }
            State("60 percent") { SenkoProgressBar({ 0.6f }) }
            State("100 percent") { SenkoProgressBar({ 1f }) }
            State("Indeterminate") { SenkoProgressBar() }
        }
    },
    section("SenkoBanner") {
        SenkoBanner(
            text = "Your file is ready", icon = { Icon(Icons.Outlined.Check, null, Modifier.size(SenkoIconSize.control)) },
            tag = "style-banner",
        ) {
            SenkoActionButton("Open", Icons.Outlined.Share, none, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
        }
    },
    section("SenkoPassingNote") {
        Row { SenkoPassingNoteHost(note) }
        SenkoActionButton("Show again", Icons.Outlined.Info, { note.show("Saved to Files", Icons.Outlined.Check) }, kind = SenkoActionKind.Secondary)
    },
    section("SenkoBadge") {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
            State("Tones") {
                Wrap {
                    SenkoBadge("Success", SenkoTone.Success)
                    SenkoBadge("Warning", SenkoTone.Warning)
                    SenkoBadge("Ember", SenkoTone.Ember)
                    SenkoBadge("Error", SenkoTone.Error)
                    SenkoBadge("Neutral", SenkoTone.Neutral)
                }
            }
            State("With a glyph (icon)") {
                Wrap {
                    SenkoBadge("2 to push", SenkoTone.Neutral, icon = Icons.Outlined.ArrowUpward)
                    SenkoBadge("1 to pull", SenkoTone.Neutral, icon = Icons.Outlined.ArrowDownward)
                }
            }
        }
    },
    section("senkoCard") {
        val colors = MaterialTheme.colorScheme
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
            State("Regular") {
                Text("A card", Modifier.fillMaxWidth().senkoCard().padding(SenkoSpace.s16), style = SenkoType.body, color = colors.onSurface)
            }
            State("Large") {
                Text("A large card", Modifier.fillMaxWidth().senkoCard(large = true).padding(SenkoSpace.s16), style = SenkoType.body, color = colors.onSurface)
            }
            State("Accent border (accent)") {
                Text("Waiting for your answer", Modifier.fillMaxWidth().senkoCard(accent = true).padding(SenkoSpace.s16), style = SenkoType.body, color = colors.onSurface)
            }
        }
    },
    section("SenkoChoiceRow") {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            SenkoChoiceRow("Automatic", selected = choice == 0, onSelect = { choice = 0 }, subtitle = "Pick for me", icon = Icons.Outlined.Star)
            SenkoChoiceRow("Always ask", selected = choice == 1, onSelect = { choice = 1 }, subtitle = "Confirm each time", icon = Icons.Outlined.Info)
            SenkoChoiceRow("Never", selected = choice == 2, onSelect = { choice = 2 })
            State("Action form") { SenkoChoiceRow("Go to slide 3", onClick = none, icon = Icons.Outlined.Star) }
        }
    },
    section("SenkoCheckbox") {
        Wrap {
            State("Unchecked") { SenkoCheckbox(!checkboxOn, { checkboxOn = !it }) }
            State("Checked") { SenkoCheckbox(checkboxOn, { checkboxOn = it }) }
            State("Destructive") { SenkoCheckbox(true, null, destructive = true) }
            State("Disabled") { SenkoCheckbox(true, null, enabled = false) }
        }
    },
    section("SenkoMark") {
        Wrap {
            State("Control") { SenkoMark() }
            State("Display") { SenkoMark(size = SenkoIconSize.display) }
            State("Hero") { SenkoMark(size = SenkoIconSize.hero) }
        }
    },
    section("SenkoEditorHeader") {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            SenkoEditorHeader({ SenkoCloseButton(none, description = "Done") }) {
                SenkoIconButton(Icons.AutoMirrored.Outlined.Undo, "Undo", none, selected = null)
                SenkoIconButton(Icons.Outlined.Share, "Share", none, selected = null)
            }
            SenkoDocumentHeading("Trip budget", SenkoEditorApp.Sheets)
            SenkoEditorTitle("Trip budget", "Saved", stateIsError = false, clickLabel = "Rename", tag = "gallery.editor.title", onClick = none)
            SenkoEditorTitle("Trip budget", "Not saved", stateIsError = true, clickLabel = "Rename", tag = "gallery.editor.title.error", app = SenkoEditorApp.Slides, onClick = none)
        }
    },
    section("SenkoKeyboardBar") {
        SenkoKeyboardBar("gallery.keyboard.tools", trailing = { SenkoAskButton("Ask Senko", none) }) {
            SenkoToolButton(Icons.Outlined.FormatBold, "Bold", on = true, onClick = none, filled = false)
            SenkoToolButton(Icons.Outlined.FormatItalic, "Italic", on = false, onClick = none, filled = false)
            SenkoToolButton(Icons.Outlined.FormatUnderlined, "Underline", on = false, onClick = none, filled = false)
        }
    },
    section("SenkoToolButton") {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
            State("Off, on, disabled") {
                Wrap {
                    SenkoToolButton(Icons.Outlined.FormatBold, "Bold", on = false, onClick = none)
                    SenkoToolButton(Icons.Outlined.FormatItalic, "Italic", on = true, onClick = none)
                    SenkoToolButton(Icons.Outlined.FormatUnderlined, "Underline", on = false, onClick = none, enabled = false)
                }
            }
            State("Stacked, menu tool, Ask") {
                Wrap {
                    SenkoStackedToolButton(Icons.Outlined.Add, "Insert row", "Insert row", enabled = true, onClick = none)
                    SenkoStackedToolButton(Icons.Outlined.Delete, "Delete row", "Delete row", enabled = true, tint = MaterialTheme.colorScheme.error, onClick = none)
                    SenkoStackedToolButton(Icons.Outlined.Add, "Brush", "Brush", enabled = true, selected = true, onClick = none)
                    SenkoMenuToolButton(Icons.Outlined.FormatBold, "Font", "Collapsed", none)
                    SenkoMenuToolButton(Icons.Outlined.FormatItalic, "Style", "Collapsed, On", none, on = true)
                    SenkoAskButton("Ask Senko", none, label = "Ask")
                }
            }
            State("Tool row and menu field") {
                Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                    SenkoToolRow(Icons.Outlined.Add, "Insert table", none)
                    SenkoToolRow(null, "Heading 1", none, selected = true, highlight = true)
                    SenkoMenuField("Manrope", Modifier.fillMaxWidth(), onClick = none)
                }
            }
        }
    },
    section("SenkoPanelHeader") {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
            val tabs = listOf("Text" to "gallery.tab.text", "Paragraph" to "gallery.tab.paragraph", "Insert" to "gallery.tab.insert")
            State("Tabs") { SenkoPanelTabs(choice, { choice = it }, tabs, "gallery.tabs", Modifier.fillMaxWidth()) }
            State("Header") {
                SenkoPanelHeader(choice, { choice = it }, tabs, "gallery.header.tabs", oneRowWidth = 360.dp) {
                    SenkoIconButton(Icons.AutoMirrored.Outlined.Undo, "Undo", none, selected = null)
                    SenkoCloseButton(none)
                }
            }
        }
    },
    section("SenkoFindBar") {
        SenkoFindBar(search, { search = it }, "Find", "gallery.find.field", count = "2 of 5", canStep = true,
            previousLabel = "Previous", nextLabel = "Next", onPrevious = none, onNext = none) {
            SenkoActionButton("Done", Icons.Outlined.Check, none, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
        }
    },

).toMap()

/** All component sections, in order, plus the sheet and dialog the buttons open. */
@Composable
internal fun ComponentSections() {
    val gallery = remember { GalleryState() }
    LaunchedEffect(Unit) { gallery.note.show("Copied to the clipboard", Icons.Outlined.Check, durationMillis = 3_600_000L) }
    StyleGalleryContent.componentNames.forEach { name ->
        Section(name) { componentSections.getValue(name).invoke(gallery) }
    }
    val colors = MaterialTheme.colorScheme
    if (gallery.sheetOpen) {
        SenkoSheetScaffold(title = "Sheet", closeTag = "style-sheet-close", onDismiss = { gallery.sheetOpen = false }) {
            Text("Sheet content", Modifier.padding(SenkoSpace.s20), style = SenkoType.body, color = colors.onSurface)
        }
    }
    if (gallery.dialogOpen) {
        SenkoDialog(
            title = "Delete this project?", text = "It cannot be brought back.",
            actions = listOf(
                SenkoDialogAction("Cancel", Icons.Outlined.Info, SenkoActionKind.Secondary) { gallery.dialogOpen = false },
                SenkoDialogAction("Delete", Icons.Outlined.Delete, SenkoActionKind.Destructive) { gallery.dialogOpen = false },
            ),
            onDismiss = { gallery.dialogOpen = false },
        )
    }
}
