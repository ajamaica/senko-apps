package com.usesenko.app.office.editor

import android.content.pm.PackageManager
import androidx.compose.runtime.ReadOnlyComposable
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.FormatAlignLeft
import androidx.compose.material.icons.outlined.FormatAlignRight
import androidx.compose.material.icons.automirrored.outlined.FormatIndentDecrease
import androidx.compose.material.icons.automirrored.outlined.FormatIndentIncrease
import androidx.compose.material.icons.automirrored.outlined.FormatListBulleted
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.ArrowDropDown
import androidx.compose.material.icons.outlined.Block
import androidx.compose.material.icons.outlined.BorderBottom
import androidx.compose.material.icons.outlined.BorderColor
import androidx.compose.material.icons.outlined.BorderLeft
import androidx.compose.material.icons.outlined.BorderRight
import androidx.compose.material.icons.outlined.BorderTop
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.FormatAlignCenter
import androidx.compose.material.icons.outlined.FormatAlignJustify
import androidx.compose.material.icons.outlined.FormatBold
import androidx.compose.material.icons.outlined.FormatClear
import androidx.compose.material.icons.outlined.FormatColorText
import androidx.compose.material.icons.outlined.FormatItalic
import androidx.compose.material.icons.outlined.FormatStrikethrough
import androidx.compose.material.icons.outlined.FormatUnderlined
import androidx.compose.material.icons.outlined.InsertPageBreak
import androidx.compose.material.icons.outlined.PhotoCamera
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.Remove
import androidx.compose.material.icons.outlined.Subscript
import androidx.compose.material.icons.outlined.Superscript
import androidx.compose.material.icons.outlined.TableChart
import androidx.compose.material.icons.outlined.TableRows
import androidx.compose.material.icons.outlined.ViewColumn
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerIcon
import androidx.compose.ui.input.pointer.pointerHoverIcon
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.office.docs.editor.DocsListKind
import com.usesenko.app.office.docs.editor.DocsToolGroup
import com.usesenko.app.office.docs.editor.DocsTools
import com.usesenko.app.office.core.OfficeCommand
import com.usesenko.app.ui.direction.numberedListGlyph
import com.usesenko.app.ui.editor.panel.AskSenkoWorkingRing
import com.usesenko.app.ui.editor.panel.askSenkoWorkingState
import com.usesenko.app.ui.components.*
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuCheck

private val Ink: Color @Composable @ReadOnlyComposable get() = OfficeChrome.ink
private val Ember: Color @Composable @ReadOnlyComposable get() = OfficeChrome.accent
private val Danger: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.error

/**
 * The colours the shared format controls ([FormatButton], [SwatchRow], [Swatches], [Tabs], the ribbon's
 * row) draw with: Docs' paper by default, or a host's theme where it provides one (Sheets, light and dark).
 */
@androidx.compose.runtime.Immutable
data class OfficeFormatPalette(
    val ink: Color, val field: Color, val secondary: Color, val accent: Color, val rule: Color, val surface: Color,
    /** The tabs' outline. */
    val outline: Color,
)

/**
 * The Style 1.0 roles of the app theme as a palette, for Docs and Sheets (light and dark): `ink`, the `raised` field,
 * `secondary`, ember, `line` for rules and the tabs' outline, and `surface`. The shared controls draw with the theme
 * itself; this is for the editors' own pieces that still read a palette (Slides').
 */
@Composable
fun officeFormatPalette(): OfficeFormatPalette {
    val c = MaterialTheme.colorScheme
    return OfficeFormatPalette(c.onSurface, c.surfaceContainerHigh, c.onSurfaceVariant, c.primary, c.outlineVariant, c.surfaceContainer, c.outlineVariant)
}

/** The light theme's roles, for content shown outside any editor's provider (a test's bare host). */
val LocalOfficeFormatPalette = androidx.compose.runtime.staticCompositionLocalOf {
    com.usesenko.app.ui.theme.DayScheme.let { c ->
        OfficeFormatPalette(c.onSurface, c.surfaceContainerHigh, c.onSurfaceVariant, c.primary, c.outlineVariant, c.surfaceContainer, c.outlineVariant)
    }
}

/** Every clickable format control shows the hand over it (SPEC "Wide layout, ribbon, shortcuts and pointer" 8). */
internal fun Modifier.hand(): Modifier = pointerHoverIcon(PointerIcon.Hand)

/**
 * One control of the format sheet and the ribbon (design spec §4, `OfficeFormatControls`): the same
 * composable, tag, label, state and command in both, laid out by [OfficeFormatSheet] (a column) or
 * [OfficeRibbon] (one row). iOS mirror: OfficeFormatControls.Item.
 */
internal sealed interface FormatItem {
    data object Font : FormatItem
    data object Size : FormatItem
    data object Bold : FormatItem
    data object Italic : FormatItem
    data object Underline : FormatItem
    data object Strike : FormatItem
    data object Superscript : FormatItem
    data object Subscript : FormatItem
    data object Highlight : FormatItem
    data object Color : FormatItem
    data object Clear : FormatItem
    data object AlignLeft : FormatItem
    data object AlignCenter : FormatItem
    data object AlignRight : FormatItem
    data object Justify : FormatItem
    data object Bullets : FormatItem
    data object Numbering : FormatItem
    data object Outdent : FormatItem
    data object Indent : FormatItem
    data object InsertTable : FormatItem
    data object Photo : FormatItem
    data object Camera : FormatItem
    data object Files : FormatItem
    data object PageBreak : FormatItem
    /** A gallery style; null is Normal. */
    data class Style(val id: String?) : FormatItem
    /** One of the cell toolbar's seven commands (the ribbon's Table tab). */
    data class Table(val command: OfficeEditorModel.TableCommand) : FormatItem
    /** A tool of DocsTools, by its id. */
    data class Tool(val id: String) : FormatItem
}

private fun toolItems(group: DocsToolGroup, model: OfficeEditorModel): List<FormatItem> = model.tools(group).map { FormatItem.Tool(it.id) }

/**
 * A tab's controls in groups, in the sheet's order (SPEC "Wide layout…" 5): Home is font and size |
 * the run toggles | highlight, color and clear | alignment | lists and indent; Insert and Styles are one
 * group each; Table is the inserts | the deletes. [camera]: the device has one (Insert › Camera).
 */
internal fun formatGroups(tab: RibbonTab, model: OfficeEditorModel, camera: Boolean = true): List<List<FormatItem>> = when (tab) {
    RibbonTab.HOME -> listOf(
        listOf(FormatItem.Font, FormatItem.Size),
        listOf(FormatItem.Bold, FormatItem.Italic, FormatItem.Underline, FormatItem.Strike, FormatItem.Superscript, FormatItem.Subscript),
        listOf(FormatItem.Highlight, FormatItem.Color, FormatItem.Clear),
        listOf(FormatItem.AlignLeft, FormatItem.AlignCenter, FormatItem.AlignRight, FormatItem.Justify),
        listOf(FormatItem.Bullets, FormatItem.Numbering, FormatItem.Outdent, FormatItem.Indent),
    )
    RibbonTab.INSERT -> listOf(listOfNotNull(
        FormatItem.InsertTable, FormatItem.Photo, FormatItem.Camera.takeIf { camera }, FormatItem.Files, FormatItem.PageBreak,
    ), toolItems(DocsToolGroup.INSERT, model))
    RibbonTab.STYLES -> listOf(model.availableStyles.map { FormatItem.Style(it.first) })
    RibbonTab.TABLE -> TABLE_COMMANDS.map { it.command }.let { commands ->
        listOf(commands.take(4).map(FormatItem::Table), commands.drop(4).map(FormatItem::Table), toolItems(DocsToolGroup.TABLE, model))
            .filter { it.isNotEmpty() }
    }
    // The text tools too (effects, underline color, emphasis mark): Home's row is full with the sheet's controls.
    // One group on each of these tabs: what doesn't fit goes to More tool by tool, not a whole group at once.
    RibbonTab.LAYOUT -> listOf(toolItems(DocsToolGroup.LAYOUT, model) + toolItems(DocsToolGroup.HOME, model))
    RibbonTab.REVIEW -> listOf(toolItems(DocsToolGroup.REVIEW, model))
    // The two view switches, then the tools of the view that is on.
    RibbonTab.VIEW -> listOf(toolItems(DocsToolGroup.VIEW, model))
    RibbonTab.CONTEXT -> listOf(toolItems(DocsToolGroup.CONTEXT, model))
}

/** Whether this device has a camera, for Insert › Camera. */
@Composable
internal fun rememberHasCamera(): Boolean {
    val context = LocalContext.current
    return remember { context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY) }
}

/**
 * [item] as the sheet ([ribbon] false) or the ribbon draws it. In the ribbon the font field is 120 dp,
 * size is its menu alone, a swatch row is a swatch button with the row in a menu, Clear is an icon,
 * and the table picker opens in a menu under Insert › Table. [onDismiss]: Insert › Table in the sheet
 * closes the sheet once inserted (the side panel passes null and stays).
 */
@Composable
internal fun FormatItemContent(item: FormatItem, model: OfficeEditorModel, ribbon: Boolean, modifier: Modifier = Modifier, onDismiss: (() -> Unit)? = null) {
    val format = model.format
    val traits = model.traits
    when (item) {
        // The ribbon's fields are at least 120 and 88 dp, and wider when their text needs it ("По умолчанию"):
        // never cut (Task 6, the same on iOS). A document's font name is data of any length: its field stops at
        // 200 dp and the name ends in "…" (fix round 1, F2). The ribbon measures its items unbounded, so the
        // label isn't weighted there.
        FormatItem.Font -> if (ribbon) FontMenu(model, modifier.widthIn(min = 120.dp), fitText = true) else FontMenu(model, modifier)
        FormatItem.Size -> if (ribbon) SizeField(model, modifier.widthIn(min = 88.dp), fitText = true) else SizeStepper(model)
        FormatItem.Bold -> FormatButton(Icons.Outlined.FormatBold, R.string.office_bold, "office.format.bold", OfficeEditorModel.Trait.BOLD in traits) {
            model.perform(OfficeCommand.BOLD)
        }
        FormatItem.Italic -> FormatButton(Icons.Outlined.FormatItalic, R.string.office_italic, "office.format.italic", OfficeEditorModel.Trait.ITALIC in traits) {
            model.perform(OfficeCommand.ITALIC)
        }
        FormatItem.Underline -> FormatButton(Icons.Outlined.FormatUnderlined, R.string.office_underline, "office.format.underline",
            OfficeEditorModel.Trait.UNDERLINE in traits) { model.perform(OfficeCommand.UNDERLINE) }
        FormatItem.Strike -> FormatButton(Icons.Outlined.FormatStrikethrough, R.string.office_strike, "office.format.strike",
            OfficeEditorModel.Trait.STRIKE in traits) { model.perform(OfficeCommand.STRIKETHROUGH) }
        FormatItem.Superscript -> FormatButton(Icons.Outlined.Superscript, R.string.office_superscript, "office.format.superscript",
            format.vertAlign == "superscript") { model.perform(OfficeCommand.SUPERSCRIPT) }
        FormatItem.Subscript -> FormatButton(Icons.Outlined.Subscript, R.string.office_subscript, "office.format.subscript",
            format.vertAlign == "subscript") { model.perform(OfficeCommand.SUBSCRIPT) }
        FormatItem.Highlight -> Swatches(ribbon, R.string.office_highlight, "office.format.highlight", Icons.Outlined.BorderColor,
            OfficeFormatChoices.HIGHLIGHTS, format.highlight, { OfficeLooks.HIGHLIGHTS[it] }) { model.setHighlight(it) }
        FormatItem.Color -> Swatches(ribbon, R.string.office_font_color, "office.format.color", Icons.Outlined.FormatColorText,
            OfficeFormatChoices.COLORS, format.color, { OfficeLooks.color(it) }) { model.setColor(it) }
        FormatItem.Clear -> if (ribbon) {
            FormatButton(Icons.Outlined.FormatClear, R.string.office_clear_formatting, "office.format.clear", null) { model.clearFormatting() }
        } else {
            ClearButton(model, modifier)
        }
        // An explicit "left", so it overrides a centered style such as Title.
        // direction: absolute ("Align left" is the paragraph's or cell's physical alignment; documents keep their own direction)
        FormatItem.AlignLeft -> FormatButton(Icons.Outlined.FormatAlignLeft, R.string.office_align_left, "office.format.left",
            format.align in listOf(null, "left", "start")) { model.perform(OfficeCommand.ALIGN_LEFT) }
        FormatItem.AlignCenter -> FormatButton(Icons.Outlined.FormatAlignCenter, R.string.office_align_center, "office.format.center",
            format.align == "center") { model.perform(OfficeCommand.ALIGN_CENTER) }
        FormatItem.AlignRight -> FormatButton(Icons.Outlined.FormatAlignRight, R.string.office_align_right, "office.format.right",
            format.align in listOf("right", "end")) { model.perform(OfficeCommand.ALIGN_RIGHT) }
        FormatItem.Justify -> FormatButton(Icons.Outlined.FormatAlignJustify, R.string.office_align_justify, "office.format.justify",
            format.align == "both") { model.perform(OfficeCommand.JUSTIFY) }
        // SPEC.md "Table editing" 9: lists aren't edited in a table cell.
        FormatItem.Bullets -> FormatButton(Icons.AutoMirrored.Outlined.FormatListBulleted, R.string.office_bullets, "office.format.bullets",
            format.list == DocsListKind.BULLET, enabled = model.canPerform(OfficeCommand.BULLETS)) { model.perform(OfficeCommand.BULLETS) }
        FormatItem.Numbering -> FormatButton(numberedListGlyph(LocalLayoutDirection.current), R.string.office_numbering, "office.format.numbering",
            format.list == DocsListKind.NUMBER, enabled = model.canPerform(OfficeCommand.NUMBERING)) { model.perform(OfficeCommand.NUMBERING) }
        // In a list, indent changes the item's level.
        // Disabled at the limit (level 8 in, level 0 out), as on iOS.
        FormatItem.Outdent -> FormatButton(Icons.AutoMirrored.Outlined.FormatIndentDecrease, R.string.office_indent_decrease, "office.format.outdent", null,
            enabled = model.canPerform(OfficeCommand.OUTDENT)) {
            model.perform(OfficeCommand.OUTDENT)
        }
        FormatItem.Indent -> FormatButton(Icons.AutoMirrored.Outlined.FormatIndentIncrease, R.string.office_indent_increase, "office.format.indent", null,
            enabled = model.canPerform(OfficeCommand.INDENT)) {
            model.perform(OfficeCommand.INDENT)
        }
        FormatItem.InsertTable -> InsertTable(model, ribbon, enabled = true, onDismiss)
        FormatItem.Photo -> InsertButton(Icons.Outlined.PhotoLibrary, R.string.office_insert_photo, "office.insert.photo", ribbon = ribbon) {
            model.pictureRequest = OfficeEditorModel.PictureRequest.Insert(OfficeEditorModel.PictureSource.PHOTOS)
        }
        FormatItem.Camera -> InsertButton(Icons.Outlined.PhotoCamera, R.string.office_insert_camera, "office.insert.camera", ribbon = ribbon) {
            model.pictureRequest = OfficeEditorModel.PictureRequest.Insert(OfficeEditorModel.PictureSource.CAMERA)
        }
        FormatItem.Files -> InsertButton(Icons.Outlined.Folder, R.string.office_insert_files, "office.insert.files", ribbon = ribbon) {
            model.pictureRequest = OfficeEditorModel.PictureRequest.Insert(OfficeEditorModel.PictureSource.FILES)
        }
        FormatItem.PageBreak -> InsertButton(Icons.Outlined.InsertPageBreak, R.string.office_insert_page_break, "office.insert.pagebreak",
            ribbon = ribbon) { model.insertPageBreak() }
        is FormatItem.Style -> StyleItem(model, item.id, ribbon)
        is FormatItem.Tool -> DocsTools.tool(item.id, model.toolInput)?.let { OfficeToolCell(it, model, ribbon, modifier) }
        is FormatItem.Table -> TABLE_COMMANDS.first { it.command == item.command }.let { entry ->
            // Read so the buttons follow the caret into and out of a table.
            model.tableTabAvailable
            model.canUndo
            model.canRedo
            TableButton(entry.icon, entry.shortLabel, entry.label, "office.ribbon.table.${entry.tag.removePrefix("office.table.")}",
                model.canRun(entry.command), modifier.widthIn(min = 64.dp), tint = if (entry.deletes) Danger else Ink) { model.run(entry.command) }
        }
    }
}

/** One of the seven table commands (SPEC.md "Table editing" 6): its icon, short and spoken labels, and the cell toolbar's tag. */
internal class TableCommandEntry(
    val command: OfficeEditorModel.TableCommand, val icon: ImageVector, @StringRes val shortLabel: Int, @StringRes val label: Int, val tag: String,
) {
    val deletes: Boolean get() = command.name.startsWith("DELETE")
}

/** Insert › Table's rows and columns (SPEC.md "Table editing" rule 7). */
internal val TABLE_ROWS = 1..20
internal val TABLE_COLUMNS = 1..10

/** The table's seven commands (insert four ways, delete three), in their order, with their tags. iOS mirror: OfficeTableCommands. */
internal val TABLE_COMMANDS = listOf(
    TableCommandEntry(OfficeEditorModel.TableCommand.INSERT_ROW_ABOVE, Icons.Outlined.BorderTop, R.string.office_table_row_above,
        R.string.office_table_insert_row_above, "office.table.rowAbove"),
    TableCommandEntry(OfficeEditorModel.TableCommand.INSERT_ROW_BELOW, Icons.Outlined.BorderBottom, R.string.office_table_row_below,
        R.string.office_table_insert_row_below, "office.table.rowBelow"),
    TableCommandEntry(OfficeEditorModel.TableCommand.INSERT_COLUMN_LEFT, Icons.Outlined.BorderLeft, R.string.office_table_column_left,
        R.string.office_table_insert_column_left, "office.table.columnLeft"),
    TableCommandEntry(OfficeEditorModel.TableCommand.INSERT_COLUMN_RIGHT, Icons.Outlined.BorderRight, R.string.office_table_column_right,
        R.string.office_table_insert_column_right, "office.table.columnRight"),
    TableCommandEntry(OfficeEditorModel.TableCommand.DELETE_ROW, Icons.Outlined.TableRows, R.string.office_table_delete_row,
        R.string.office_table_delete_row, "office.table.deleteRow"),
    TableCommandEntry(OfficeEditorModel.TableCommand.DELETE_COLUMN, Icons.Outlined.ViewColumn, R.string.office_table_delete_column,
        R.string.office_table_delete_column, "office.table.deleteColumn"),
    TableCommandEntry(OfficeEditorModel.TableCommand.DELETE_TABLE, Icons.Outlined.TableChart, R.string.office_table_delete_table,
        R.string.office_table_delete_table, "office.table.deleteTable"),
)

/** The format panel's tabs ([SenkoPanelTabs]), for Slides' format sheet: label resources and tags. */
@Composable
internal fun Tabs(tab: Int, onTab: (Int) -> Unit, tabs: List<Pair<Int, String>>, groupTag: String, modifier: Modifier) =
    SenkoPanelTabs(tab, onTab, tabs.map { stringResource(it.first) to it.second }, groupTag, modifier)

// style: exception (Style composition: composes the model-free FontMenu; draws no control look of its own)
@Composable internal fun FontMenu(model: OfficeEditorModel, modifier: Modifier, fitText: Boolean = false) =
    FontMenu(model.format.font, { model.setFont(it) }, modifier, fitText)

/**
 * The font field and its list (Docs' fonts, Default first): [current] null is Default. Model-free, for any editor
 * (Docs, Sheets); [tag] names the field, and each item is "[tag].‹name›".
 */
// style: exception (Style composition: composes SenkoMenuField and SenkoMenu; the names drawn in their own faces are document content)
@Composable internal fun FontMenu(
    current: String?, onPick: (String?) -> Unit, modifier: Modifier, fitText: Boolean = false, tag: String = "office.format.font",
    enabled: Boolean = true,
) {
    var open by rememberSaveable { mutableStateOf(false) }
    val default = stringResource(R.string.office_default)
    val label = stringResource(R.string.office_font)
    val value = current ?: default
    val faces = remember { mutableMapOf<String, FontFamily>() }
    Box(if (fitText) Modifier else modifier) {
        SenkoMenuField(value, (if (fitText) modifier else Modifier.fillMaxWidth()).semantics { contentDescription = "$label, $value" }.testTag(tag),
            fitText, maxWidth = if (fitText && current != null) FONT_FIELD_MAX else null, enabled = enabled) { open = true }
        SenkoMenu(open, { open = false }, modifier = Modifier.semantics { testTagsAsResourceId = true }, minWidth = MENU_MIN_WIDTH) {
            OfficeFormatChoices.FONTS.forEach { font ->
                SenkoMenuItem(
                    font ?: default,
                    onClick = { open = false; onPick(font) },
                    modifier = Modifier.hand().testTag("$tag.${font ?: "Default"}"),
                    selected = current == font,
                    check = SenkoMenuCheck.Trailing,
                    // Each name in its own face, as iOS's menu shows it.
                    labelFont = font?.let { faces.getOrPut(it) { FontFamily(OfficeLooks.typeface(it, android.graphics.Typeface.NORMAL)) } },
                )
            }
        }
    }
}

/** − [size ▾] +: the field opens the size list (with Default); the stepper moves one listed size. */
@Composable
internal fun SizeStepper(model: OfficeEditorModel) = SizeStepper(model.displayedPoints, { model.setSize(it?.let { points -> points * 2 }) })

/**
 * − [size ▾] +, model-free: [points] null is mixed (no stepping); [onPick] gets a size in points, or null for
 * Default. [tag] names the field; the steppers are "[tag].smaller" and "[tag].larger".
 */
@Composable
internal fun SizeStepper(points: Int?, onPick: (Int?) -> Unit, tag: String = "office.format.size", enabled: Boolean = true) {
    Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
        // Mixed sizes (null) can't step: one size for all would flatten a heading into body text.
        FormatButton(Icons.Outlined.Remove, R.string.office_size_smaller, "$tag.smaller", null, enabled = enabled && points != null) {
            points?.let { onPick(OfficeFormatChoices.step(it, -1)) }
        }
        SizeField(points, onPick, Modifier.widthIn(min = 84.dp), tag = tag, enabled = enabled)
        FormatButton(Icons.Outlined.Add, R.string.office_size_larger, "$tag.larger", null, enabled = enabled && points != null) {
            points?.let { onPick(OfficeFormatChoices.step(it, 1)) }
        }
    }
}

/** [size ▾]: the size list, with Default. The ribbon shows it alone (Word's ribbon field), 88 dp: "28 pt" and its ▾. */
// style: exception (Style composition: composes the model-free SizeField; draws no control look of its own)
@Composable internal fun SizeField(model: OfficeEditorModel, modifier: Modifier = Modifier.width(RIBBON_SIZE_FIELD), fitText: Boolean = false) =
    SizeField(model.displayedPoints, { model.setSize(it?.let { points -> points * 2 }) }, modifier, fitText)

/** [size ▾], model-free: [onPick] gets a listed size in points, or null for Default; each item is "[tag].‹size›". */
// style: exception (Style composition: composes SenkoMenuField and SenkoMenu; draws no control look of its own)
@Composable internal fun SizeField(
    points: Int?, onPick: (Int?) -> Unit, modifier: Modifier = Modifier, fitText: Boolean = false, tag: String = "office.format.size",
    enabled: Boolean = true,
    /** Show the number alone ("11", as Excel's ribbon does); TalkBack still hears "11 pt". */
    numberOnly: Boolean = false,
    /** List Default first (Docs, Sheets); Slides has no default size to go back to and leaves it out. */
    showDefault: Boolean = true,
    /** The text with no size (nothing or a mixed selection); null shows the field's name, as before. */
    empty: String? = null,
) {
    var open by rememberSaveable { mutableStateOf(false) }
    val label = stringResource(R.string.office_size)
    val value = points?.let { stringResource(R.string.office_size_points, it) } ?: empty ?: label
    val shown = if (numberOnly && points != null) points.toString() else value
    Box {
        SenkoMenuField(shown, modifier.semantics { contentDescription = "$label, $value" }.testTag(tag), fitText, enabled = enabled) { open = true }
        SenkoMenu(open, { open = false }, modifier = Modifier.semantics { testTagsAsResourceId = true }, minWidth = MENU_MIN_WIDTH) {
            if (showDefault) SenkoMenuItem(
                stringResource(R.string.office_default),
                onClick = { open = false; onPick(null) },
                modifier = Modifier.hand().testTag("$tag.Default"),
            )
            OfficeFormatChoices.SIZES.forEach { size ->
                SenkoMenuItem(
                    "$size",
                    onClick = { open = false; onPick(size) },
                    modifier = Modifier.hand().testTag("$tag.$size"),
                    selected = points == size,
                    check = SenkoMenuCheck.Trailing,
                )
            }
        }
    }
}

/** The ribbon's font field at its widest: a longer font name ends in "…" (Task 6 fix round 1, F2; iOS: 200 pt). */
internal val FONT_FIELD_MAX = 200.dp

/** The ribbon's size field: "28 pt" and its ▾. */
internal val RIBBON_SIZE_FIELD = 88.dp

/** A popup menu's least width: Material's own, as these menus were before they were Style menus. */
internal val MENU_MIN_WIDTH = 112.dp

/** Highlight or font color: the labelled swatch row in the sheet; in the ribbon a 56 × 48 swatch button whose menu holds the same row. */
@Composable
internal fun Swatches(
    ribbon: Boolean, @StringRes title: Int, tag: String, icon: ImageVector, choices: List<Pair<Int, String?>>, current: String?,
    colorOf: (String) -> Int?, enabled: Boolean = true, onPick: (String?) -> Unit,
) {
    if (!ribbon) return SwatchRow(title, tag, choices, current, colorOf, enabled, onPick)
    val colors = MaterialTheme.colorScheme
    var open by remember { mutableStateOf(false) }
    val label = stringResource(title)
    val state = stringResource(if (open) R.string.office_expanded else R.string.office_collapsed)
    val fill = current?.let(colorOf)?.let(::Color)
    Box {
        Column(
            Modifier.size(56.dp, 48.dp).clip(RoundedCornerShape(SenkoRadius.md)).clickable(enabled = enabled) { open = true }.hand()
                .semantics(mergeDescendants = true) { contentDescription = label; role = Role.DropdownList; stateDescription = state }
                .testTag(tag),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(icon, null, tint = colors.onSurface, modifier = Modifier.size(SenkoIconSize.control).alpha(if (enabled) 1f else SenkoOpacity.disabled))
                Icon(Icons.Outlined.ArrowDropDown, null, tint = colors.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.inline))
            }
            // The current choice under the icon, as Word's ribbon shows it (`line` while there is none).
            Box(Modifier.padding(top = 2.dp).size(24.dp, 4.dp).background(fill ?: colors.outlineVariant))
        }
        SenkoMenu(open, { open = false }, modifier = Modifier.semantics { testTagsAsResourceId = true }, minWidth = MENU_MIN_WIDTH) {
            Box(Modifier.padding(horizontal = 12.dp, vertical = 4.dp)) {
                SwatchRow(title, tag, choices, current, colorOf, enabled) { open = false; onPick(it) }
            }
        }
    }
}

/** A labelled row of round swatches; the first (null) is None / Automatic, drawn with a slash. */
@Composable
internal fun SwatchRow(
    @StringRes title: Int, tag: String, choices: List<Pair<Int, String?>>, current: String?,
    colorOf: (String) -> Int?, enabled: Boolean = true, onPick: (String?) -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(stringResource(title), color = colors.onSurfaceVariant, style = SenkoType.footnote)
        Row(
            Modifier.horizontalScroll(rememberScrollState()).then(if (enabled) Modifier else Modifier.alpha(SenkoOpacity.disabled)),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            choices.forEach { (name, value) ->
                val description = stringResource(name)
                val on = current == value
                val fill = value?.let(colorOf)?.let(::Color)
                Box(
                    Modifier.size(40.dp).clip(CircleShape)
                        // The picker's selection ring is chrome: the strong border in ember.
                        .border(if (on) SenkoBorder.strong else SenkoBorder.regular, if (on) colors.primary else colors.outlineVariant, CircleShape)
                        .padding(4.dp).clip(CircleShape).background(fill ?: colors.surfaceContainerHigh)
                        .clickable(enabled = enabled) { onPick(value) }.hand()
                        .semantics { contentDescription = description; role = Role.RadioButton; selected = on }
                        .testTag("$tag.${value ?: "none"}"),
                    contentAlignment = Alignment.Center,
                ) {
                    if (fill == null) Icon(Icons.Outlined.Block, null, tint = colors.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.control))
                }
            }
        }
    }
}

/** The sheet's Clear Formatting: its icon and label on a 44 dp tool row. */
// style: exception (Style composition: composes SenkoToolRow; draws no control look of its own)
@Composable private fun ClearButton(model: OfficeEditorModel, modifier: Modifier) {
    val clear = stringResource(R.string.office_clear_formatting)
    SenkoToolRow(Icons.Outlined.FormatClear, clear, { model.clearFormatting() },
        modifier.testTag("office.format.clear"), minHeight = SenkoEditorMetrics.fieldHeight, onClickLabel = clear)
}

/**
 * A 44 dp format tool ([SenkoToolButton]). [on] null is a one-shot action (indent), with no on/off state. [selectedTrait]
 * adds the selected state to a toggle's On/Off for TalkBack (Slides, spec 2026-10-13 §6); Docs and Sheets keep the default.
 */
// style: exception (Style composition: composes SenkoToolButton; draws no control look of its own)
@Composable internal fun FormatButton(
    icon: ImageVector, @StringRes label: Int, tag: String, on: Boolean?, filled: Boolean = true, enabled: Boolean = true,
    selectedTrait: Boolean = false, onClick: () -> Unit,
) = SenkoToolButton(icon, stringResource(label), on, onClick, Modifier.testTag(tag), filled, enabled, selectedTrait)

/**
 * Ask Senko (phase 5): the ember Senko mark, labelled "Ask Senko", that opens Ask Senko's chat panel, on the keyboard bar,
 * in the format sheet's header and in the top bar: the size of the icons beside it, in their [tint], greyed when [enabled]
 * is false. The ids ([tag]: `office.editor.draft`, `office.format.draft`, `office.editor.topDraft`) are Draft with Senko's,
 * which the UI tests key on.
 */
// style: exception (Style composition: composes SenkoIconButton and SenkoMark with the working ring; draws no control look of its own)
@Composable internal fun AskButton(enabled: Boolean, tag: String, tint: Color, working: Boolean = false, onClick: () -> Unit) {
    SenkoIconButton(stringResource(R.string.office_ask), onClick, selected = null, enabled = enabled,
        modifier = Modifier.hand().testTag(tag).askSenkoWorkingState(working)) {
        // The panel minimized while Senko works: a ring turns around the mark (AskSenkoWorkingRing).
        AskSenkoWorkingRing(working, color = Ember) { SenkoMark(SenkoIconSize.large, tint) }
    }
}

/**
 * Insert › Table: in the sheet, the picker opens under the button; in the ribbon, in a menu anchored to
 * it. A cell holds paragraphs only (SPEC.md "Table editing" 1), so it is disabled in a cell. [onDismiss]:
 * the sheet closes to show the table (the side panel and the ribbon stay; iOS: insertTable).
 */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
private fun InsertTable(model: OfficeEditorModel, ribbon: Boolean, enabled: Boolean, onDismiss: (() -> Unit)?) {
    var choosing by rememberSaveable { mutableStateOf(false) }
    var rows by rememberSaveable { mutableStateOf(3) }
    var columns by rememberSaveable { mutableStateOf(3) }
    fun insert() {
        choosing = false
        model.insertTable(rows, columns)
        onDismiss?.invoke()
    }
    if (!ribbon) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            InsertButton(Icons.Outlined.TableChart, R.string.office_insert_table, "office.insert.table", enabled = enabled) { choosing = !choosing }
            if (choosing && enabled) TablePicker(rows, columns, { rows = it }, { columns = it }, Modifier.fillMaxWidth(), onInsert = ::insert)
        }
        return
    }
    Box {
        InsertButton(Icons.Outlined.TableChart, R.string.office_insert_table, "office.insert.table", enabled = enabled, ribbon = true) { choosing = true }
        SenkoMenu(choosing && enabled, { choosing = false }, modifier = Modifier.semantics { testTagsAsResourceId = true }, minWidth = MENU_MIN_WIDTH) {
            TablePicker(rows, columns, { rows = it }, { columns = it }, Modifier.width(280.dp).padding(horizontal = 8.dp), onInsert = ::insert)
        }
    }
}

/**
 * Rows and columns steppers, a preview of the grid, and Insert. [tagPrefix], [background] and [ink] let another
 * editor (Slides) tag and theme it; Docs passes none of them and draws exactly as before.
 */
@Composable
internal fun TablePicker(
    rows: Int, columns: Int, onRows: (Int) -> Unit, onColumns: (Int) -> Unit, modifier: Modifier,
    tagPrefix: String = "office.insert.table", background: Color = MaterialTheme.colorScheme.surfaceContainerHigh, ink: Color = Ink,
    onInsert: () -> Unit,
) {
    Column(
        modifier.clip(RoundedCornerShape(SenkoRadius.md)).background(background).padding(14.dp).testTag("$tagPrefix.picker"),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Stepper(stringResource(R.string.office_insert_table_rows, rows), rows, TABLE_ROWS, onRows,
            R.string.office_insert_table_fewer_rows, R.string.office_insert_table_more_rows, "$tagPrefix.rows", ink)
        Stepper(stringResource(R.string.office_insert_table_columns, columns), columns, TABLE_COLUMNS, onColumns,
            R.string.office_insert_table_fewer_columns, R.string.office_insert_table_more_columns, "$tagPrefix.columns", ink)
        // A small preview of the grid being picked.
        Column(Modifier.widthIn(max = 220.dp).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            repeat(minOf(rows, 8)) {
                Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                    repeat(columns) { Box(Modifier.weight(1f).heightIn(min = 8.dp).background(Ember.copy(alpha = 0.25f))) }
                }
            }
        }
        SenkoActionButton(stringResource(R.string.office_insert_table_button, rows, columns), Icons.Outlined.TableChart, onInsert,
            fillWidth = true, modifier = Modifier.fillMaxWidth().hand().testTag("$tagPrefix.insert"))
    }
}

/** "[label]   − +": [value] within [range]. */
@Composable
private fun Stepper(label: String, value: Int, range: IntRange, onChange: (Int) -> Unit, @StringRes fewer: Int, @StringRes more: Int, tag: String, ink: Color = Ink) {
    Row(Modifier.fillMaxWidth().testTag(tag), verticalAlignment = Alignment.CenterVertically) {
        Text(label, color = ink, modifier = Modifier.weight(1f))
        FormatButton(Icons.Outlined.Remove, fewer, "$tag.decrease", null, enabled = value > range.first) { onChange(value - 1) }
        Spacer(Modifier.width(6.dp))
        FormatButton(Icons.Outlined.Add, more, "$tag.increase", null, enabled = value < range.last) { onChange(value + 1) }
    }
}

/** An Insert tab button ([SenkoToolRow]): the full width of the sheet, or (the ribbon) as wide as its icon and label, 48 dp tall. */
// style: exception (Style composition: composes SenkoToolRow; draws no control look of its own)
@Composable internal fun InsertButton(icon: ImageVector, @StringRes label: Int, tag: String, enabled: Boolean = true, ribbon: Boolean = false, onClick: () -> Unit) =
    SenkoToolRow(icon, stringResource(label), onClick, Modifier.testTag(tag), enabled = enabled, compact = ribbon)

/** A gallery style's name in the user's language; a style outside the gallery keeps the document's name. */
@Composable
private fun styleName(id: String?, name: String): String = when (id) {
    "Title" -> stringResource(R.string.office_style_title)
    "Subtitle" -> stringResource(R.string.office_style_subtitle)
    "Heading1" -> stringResource(R.string.office_style_heading1)
    "Heading2" -> stringResource(R.string.office_style_heading2)
    "Heading3" -> stringResource(R.string.office_style_heading3)
    null -> stringResource(R.string.office_style_normal)
    "Quote" -> stringResource(R.string.office_style_quote)
    else -> name
}

/** A gallery style: Heading 1–3 and Normal through their commands (plan ruling 8), the others directly (no command). */
private fun applyStyle(model: OfficeEditorModel, id: String?) {
    val command = when (id) {
        "Heading1" -> OfficeCommand.HEADING1
        "Heading2" -> OfficeCommand.HEADING2
        "Heading3" -> OfficeCommand.HEADING3
        null -> OfficeCommand.NORMAL
        else -> null
    }
    if (command != null) model.perform(command) else model.applyStyle(id)
}

/** Stands for "mixed" where a style id (null is Normal) is compared. */
private const val MIXED = "\u0000mixed"

/**
 * A gallery style, its name drawn in its own look, like Word's gallery: a full-width row in the sheet,
 * a button as wide as its name in the ribbon (never cut, Task 6). Paragraphs of different styles check none.
 */
@Composable
private fun StyleItem(model: OfficeEditorModel, id: String?, ribbon: Boolean) {
    val current = model.format.let { if (it.stylesMixed) MIXED else it.style }
    val name = model.availableStyles.firstOrNull { it.first == id }?.second ?: return
    val look = OfficeLooks.look(id)
    val on = current == id
    SenkoToolRow(
        null, styleName(id, name), { applyStyle(model, id) }, Modifier.testTag("office.format.style.${id ?: "Normal"}"),
        compact = ribbon, selected = on, highlight = ribbon && on,
        trailing = if (on && !ribbon) ({ Icon(Icons.Outlined.Check, null, tint = Ember) }) else null,
    ) {
        Text(
            styleName(id, name), color = OfficeChrome.sample(look.color), maxLines = 1, overflow = TextOverflow.Ellipsis,
            fontSize = (if (ribbon) minOf(look.points, 18f) else minOf(look.points * 1.2f, 28f)).sp,
            fontWeight = if (look.bold) FontWeight.SemiBold else FontWeight.Normal,
            fontStyle = if (look.italic) FontStyle.Italic else FontStyle.Normal,
            modifier = if (ribbon) Modifier else Modifier.weight(1f),
        )
    }
}

/** A table command button ([SenkoStackedToolButton]): its icon over a short label; [description] is what TalkBack reads. */
// style: exception (Style composition: composes SenkoStackedToolButton; draws no control look of its own)
@Composable internal fun TableButton(
    icon: ImageVector, @StringRes label: Int, @StringRes description: Int, tag: String, enabled: Boolean, modifier: Modifier = Modifier,
    tint: Color = Color.Unspecified,
    /** Icons at the top, so a two-line label's icon lines up with its one-line neighbours' (Sheets' ribbon). */
    alignTop: Boolean = false,
    onClick: () -> Unit,
) = SenkoStackedToolButton(icon, stringResource(label), stringResource(description), enabled, modifier.testTag(tag), tint, alignTop, onClick = onClick)
