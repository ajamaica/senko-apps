package com.usesenko.app.office.editor

import android.content.pm.PackageManager
import androidx.compose.runtime.ReadOnlyComposable
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.FormatIndentDecrease
import androidx.compose.material.icons.automirrored.outlined.FormatIndentIncrease
import androidx.compose.material.icons.automirrored.outlined.FormatListBulleted
import androidx.compose.material.icons.automirrored.outlined.Redo
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.ArrowDropDown
import androidx.compose.material.icons.outlined.Block
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.FormatAlignCenter
import androidx.compose.material.icons.outlined.FormatAlignJustify
import androidx.compose.material.icons.outlined.FormatBold
import androidx.compose.material.icons.outlined.FormatClear
import androidx.compose.material.icons.outlined.FormatItalic
import androidx.compose.material.icons.outlined.FormatStrikethrough
import androidx.compose.material.icons.outlined.FormatUnderlined
import androidx.compose.material.icons.outlined.Remove
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.InsertPageBreak
import androidx.compose.material.icons.outlined.PhotoCamera
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.Subscript
import androidx.compose.material.icons.outlined.TableChart
import androidx.compose.material.icons.outlined.Superscript
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.VerticalDivider
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.CollectionInfo
import androidx.compose.ui.semantics.CollectionItemInfo
import androidx.compose.ui.semantics.collectionInfo
import androidx.compose.ui.semantics.collectionItemInfo
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.office.docs.editor.DocsToolGroup
import com.usesenko.app.office.docs.editor.DocsListKind
import com.usesenko.app.office.core.OfficeCommand
import com.usesenko.app.office.core.OfficeLayout
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoPanelHeader
import com.usesenko.app.ui.theme.LocalSenkoPalette
import com.usesenko.app.ui.theme.SenkoType
import androidx.compose.foundation.layout.RowScope

private val Ink: Color @Composable @ReadOnlyComposable get() = OfficeChrome.ink
private val Ember: Color @Composable @ReadOnlyComposable get() = OfficeChrome.accent

/**
 * The "Aa" formatting sheet (design spec §6): font, size, B I U S, superscript
 * and subscript, highlight, font color, clear formatting, alignment and indent
 * on Home, pictures and page breaks on Insert, and the style gallery on
 * Styles. The caller hides the keyboard
 * before showing it, so it never sits under the keyboard, and it leaves the
 * page's selection where it is. On a wide window the same content is the side
 * panel instead ([OfficeFormatPanel]). iOS mirror: OfficeFormatSheet.swift.
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalComposeUiApi::class)
@Composable
fun OfficeFormatSheet(
    model: OfficeEditorModel, onTop: (Float) -> Unit = {},
    /** The open tab, when the caller keeps it (the editor: it survives the sheet becoming the panel); null: the sheet's own. */
    tab: Int? = null, onTab: (Int) -> Unit = {},
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.background,
        contentColor = Ink,
        // A light scrim, so the change shows on the page behind the sheet.
        scrimColor = LocalSenkoPalette.current.scrim,
        // The sheet is a window of its own: its tags are exposed there too.
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("office.format.sheet"),
    ) {
        OfficeFormatContent(model, onDismiss, onTop, tab, onTab)
    }
}

/**
 * Format beside the page on a wide window (plan rulings 7 and 8): the sheet's
 * tabs in a 320 dp column with a divider at its start. It doesn't cover the
 * page, so the selection needs no scrolling above it. At 320 dp the header
 * always takes two rows (ruling 10).
 */
@Composable
fun OfficeFormatPanel(model: OfficeEditorModel, onDismiss: () -> Unit, modifier: Modifier = Modifier, tab: Int? = null, onTab: (Int) -> Unit = {}) {
    Row(
        modifier.width(OfficeLayout.SIDE_PANEL_WIDTH.dp).fillMaxHeight().background(MaterialTheme.colorScheme.background)
            .testTag("office.format.panel"),
    ) {
        VerticalDivider(color = OfficeChrome.rule)
        Box(Modifier.weight(1f).padding(top = 12.dp)) {
            CompositionLocalProvider(LocalContentColor provides Ink) {
                OfficeFormatContent(model, onDismiss, onTop = null, tab, onTab)
            }
        }
    }
}

/** The sheet's and the panel's content: the header (tabs and buttons) over the open tab. [onTop] gets where it starts on screen (the sheet only). */
@Composable
private fun OfficeFormatContent(model: OfficeEditorModel, onDismiss: () -> Unit, onTop: ((Float) -> Unit)?, shownTab: Int?, onTab: (Int) -> Unit) {
    var ownTab by rememberSaveable { mutableStateOf(0) }
    val tab = shownTab ?: ownTab
    val placed = if (onTop == null) Modifier else Modifier.onGloballyPositioned { onTop(it.localToScreen(Offset.Zero).y) }
    // Where the sheet starts on screen, so the page can keep its selection above it.
    Column(Modifier.fillMaxWidth().then(placed).padding(horizontal = 16.dp)) {
        Header(model, tab, { ownTab = it; onTab(it) }, onDismiss)
        Spacer(Modifier.size(12.dp))
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            when (tab) {
                0 -> HomeTab(model, panel = onTop == null)
                1 -> InsertTab(model, panel = onTop == null, onDismiss)
                2 -> StylesTab(model)
                else -> OfficeToolSections(model)
            }
        }
    }
}

/** The fonts, sizes and swatches iOS offers (OfficeFormatSheet.swift); null is Default / Automatic / None. */
object OfficeFormatChoices {
    val FONTS: List<String?> = listOf(null, "Aptos", "Calibri", "Arial", "Helvetica Neue", "Georgia",
        "Times New Roman", "Courier New", "Avenir Next", "Verdana")
    val SIZES = listOf(8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 72)
    val COLORS: List<Pair<Int, String?>> = listOf(
        R.string.office_color_automatic to null, R.string.office_color_black to "000000", R.string.office_color_gray to "595959",
        R.string.office_color_red to "C00000", R.string.office_color_orange to "ED7D31", R.string.office_color_gold to "FFC000",
        R.string.office_color_green to "70AD47", R.string.office_color_blue to "4472C4", R.string.office_color_navy to "1F3864",
        R.string.office_color_purple to "7030A0",
    )
    val HIGHLIGHTS: List<Pair<Int, String?>> = listOf(
        R.string.office_color_none to null, R.string.office_color_yellow to "yellow", R.string.office_color_green to "green",
        R.string.office_color_cyan to "cyan", R.string.office_color_pink to "magenta", R.string.office_color_red to "red",
        R.string.office_color_blue to "blue", R.string.office_color_gray to "lightGray",
    )

    /** Word's Grow / Shrink Font: the next listed size up or down from [points] (11 when mixed). */
    fun step(points: Int?, by: Int): Int {
        val current = points ?: 11
        return if (by > 0) SIZES.firstOrNull { it > current } ?: SIZES.last() else SIZES.lastOrNull { it < current } ?: SIZES.first()
    }
}

@Composable
private fun Header(model: OfficeEditorModel, tab: Int, onTab: (Int) -> Unit, onDismiss: () -> Unit) {
    // Five buttons beside the tabs leave them too little room on a phone (they ellipsize to "H…"): there, the
    // buttons go on a row of their own above full-width tabs.
    SenkoPanelHeader(tab, onTab, SHEET_TABS.map { stringResource(it.first) to it.second }, "office.format.tab", HEADER_ONE_ROW_WIDTH) {
        HeaderButtons(model, onDismiss)
    }
}

/** Wide enough for the tabs' labels beside the header's five buttons. */
private val HEADER_ONE_ROW_WIDTH = 420.dp

/** The sheet's four tabs: Home, Insert, Styles and More (the ribbon adds Table in a cell). */
private val SHEET_TABS = listOf(
    R.string.office_format_home to "office.format.tab.home",
    R.string.office_format_insert to "office.format.tab.insert",
    R.string.office_format_styles to "office.format.tab.styles",
    R.string.office_more to "office.format.tab.more",
)

@Composable
private fun RowScope.HeaderButtons(model: OfficeEditorModel, onDismiss: () -> Unit) {
    // Ask Senko: the sheet goes, then the panel opens with the selection on its chip.
    AskButton(model.askEnabled, "office.format.draft", tint = Ember) {
        model.requestAsk(withSelection = true)
        onDismiss()
    }
    SenkoIconButton(Icons.AutoMirrored.Outlined.Undo, stringResource(R.string.office_undo), { model.perform(OfficeCommand.UNDO) },
        selected = null, enabled = model.canUndo, modifier = Modifier.hand().testTag("office.format.undo"))
    SenkoIconButton(Icons.AutoMirrored.Outlined.Redo, stringResource(R.string.office_redo), { model.perform(OfficeCommand.REDO) },
        selected = null, enabled = model.canRedo, modifier = Modifier.hand().testTag("office.format.redo"))
    SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.office_close), onDismiss, selected = null,
        modifier = Modifier.hand().testTag("office.format.close"))
}

/**
 * Home: [formatGroups] laid out as the sheet always has: font and size, the run toggles, highlight and
 * color, alignment, lists and indent, then Clear Formatting.
 */
@Composable
private fun HomeTab(model: OfficeEditorModel, panel: Boolean = false) {
    val (fontAndSize, toggles, colors, alignment, lists) = formatGroups(RibbonTab.HOME, model)
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            for (item in fontAndSize) FormatItemContent(item, model, ribbon = false, modifier = if (item == FormatItem.Font) Modifier.weight(1f) else Modifier)
        }
        // In the 320 dp side panel 4 dp apart, so six 44 dp buttons keep their 48 dp touch targets (Task 5 audit);
        // the sheet keeps its 6 dp.
        Row(horizontalArrangement = Arrangement.spacedBy(if (panel) 4.dp else 6.dp)) {
            for (item in toggles) FormatItemContent(item, model, ribbon = false)
        }
        for (item in colors) if (item != FormatItem.Clear) FormatItemContent(item, model, ribbon = false)
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            for (item in alignment) FormatItemContent(item, model, ribbon = false)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            for (item in lists) {
                // The indent buttons at the row's end.
                if (item == FormatItem.Outdent) Spacer(Modifier.weight(1f))
                FormatItemContent(item, model, ribbon = false)
            }
        }
        if (FormatItem.Clear in colors) FormatItemContent(FormatItem.Clear, model, ribbon = false)
        for (tool in model.tools(DocsToolGroup.HOME)) OfficeToolCell(tool, model, ribbon = false)
    }
}

/**
 * Table, Photo, Camera (where there is one), Files and Page Break. The pickers
 * are the screen's (model.pictureRequest). A cell holds paragraphs only
 * (SPEC.md "Table editing" 1), so all of them are disabled while a cell is
 * focused. Table opens a rows × columns picker (rule 7: 1–20 × 1–10, 3 × 3 at
 * first). Inserting a table closes the sheet but not the side panel ([panel]).
 * iOS mirror: OfficeFormatSheet.insertTab.
 */
@Composable
private fun InsertTab(model: OfficeEditorModel, panel: Boolean, onDismiss: () -> Unit) {
    val camera = rememberHasCamera()
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        // The Table tab's commands show here while the caret is in a table (the ribbon has them as its Table tab):
        // first, since they are what the caret's place calls for and the list below is long.
        if (model.tableTabAvailable) {
            Text(stringResource(R.string.office_table), color = Ink, style = SenkoType.emphasis(SenkoType.body),
                modifier = Modifier.testTag("office.insert.table"))
            for (item in formatGroups(RibbonTab.TABLE, model).flatten()) FormatItemContent(item, model, ribbon = false)
            Text(stringResource(R.string.office_format_insert), color = Ink, style = SenkoType.emphasis(SenkoType.body),
                modifier = Modifier.padding(top = 8.dp))
        }
        for (item in formatGroups(RibbonTab.INSERT, model, camera).flatten()) {
            FormatItemContent(item, model, ribbon = false, onDismiss = if (panel) null else onDismiss)
        }
    }
}

@Composable
private fun StylesTab(model: OfficeEditorModel) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (item in formatGroups(RibbonTab.STYLES, model).flatten()) FormatItemContent(item, model, ribbon = false)
    }
}
