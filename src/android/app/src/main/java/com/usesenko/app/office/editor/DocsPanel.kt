package com.usesenko.app.office.editor

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import com.usesenko.app.R
import com.usesenko.app.office.docs.editor.DocsEditorTool
import com.usesenko.app.office.docs.editor.DocsToolGroup
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

/**
 * The body of Docs' tool panel for one of its groups ([docsToolGroups]); the shell draws the header and presents it.
 * Format: what is selected first (a chart, a header), then font, size, run and paragraph formatting, Layout, and the tools
 * of the view that is on. Insert: the table commands while the caret is in a table, then the inserts. Styles: the style
 * gallery. Review: comments and tracked changes. iOS twin: DocsPanel.swift.
 */
@Composable
internal fun DocsPanel(model: OfficeEditorModel, group: String) = CompositionLocalProvider(LocalContentColor provides OfficeChrome.ink) {
    // Each group starts at its top.
    key(group) {
        Column(
            Modifier.fillMaxSize().verticalScroll(rememberScrollState())
                .padding(start = SenkoSpace.s16, end = SenkoSpace.s16, bottom = SenkoSpace.s24).testTag("office.docs.panel"),
        ) {
            when (group) {
                DocsGroup.INSERT -> Insert(model)
                DocsGroup.STYLES -> Items(model, formatGroups(RibbonTab.STYLES, model).flatten())
                DocsGroup.REVIEW -> Column(Modifier.testTag("office.tools.review"), Arrangement.spacedBy(SenkoSpace.s8)) {
                    for (tool in model.tools(DocsToolGroup.REVIEW)) OfficeToolCell(tool, model, ribbon = false)
                }
                else -> Format(model)
            }
        }
    }
}

@Composable
private fun Items(model: OfficeEditorModel, items: List<FormatItem>) = Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
    for (item in items) FormatItemContent(item, model, ribbon = false)
}

@Composable
private fun Title(text: Int, modifier: Modifier = Modifier) =
    Text(stringResource(text), modifier.semantics { heading() }, color = OfficeChrome.ink, style = SenkoType.emphasis(SenkoType.body))

/** A titled list of tools; nothing without tools. */
@Composable
private fun Section(model: OfficeEditorModel, title: Int, id: String, tools: List<DocsEditorTool>) {
    if (tools.isEmpty()) return
    Column(Modifier.testTag("office.tools.$id"), Arrangement.spacedBy(SenkoSpace.s8)) {
        Title(title)
        for (tool in tools) OfficeToolCell(tool, model, ribbon = false)
    }
}

/** [formatGroups]' Home laid out in rows, between what is selected and the page's own tools. */
@Composable
private fun Format(model: OfficeEditorModel) {
    val (fontAndSize, toggles, colors, alignment, lists) = formatGroups(RibbonTab.HOME, model)
    Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s14)) {
        if (model.contextTitle != 0) Section(model, model.contextTitle, "context", model.tools(DocsToolGroup.CONTEXT))
        Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s10), verticalAlignment = Alignment.CenterVertically) {
            for (item in fontAndSize) FormatItemContent(item, model, ribbon = false, modifier = if (item == FormatItem.Font) Modifier.weight(1f) else Modifier)
        }
        // 4 apart, so the six 44 dp buttons keep their 48 dp touch targets.
        Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
            for (item in toggles) FormatItemContent(item, model, ribbon = false)
        }
        for (item in colors) if (item != FormatItem.Clear) FormatItemContent(item, model, ribbon = false)
        Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4), verticalAlignment = Alignment.CenterVertically) {
            for (item in alignment) FormatItemContent(item, model, ribbon = false)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4), verticalAlignment = Alignment.CenterVertically) {
            for (item in lists) {
                // The indent buttons at the row's end.
                if (item == FormatItem.Outdent) Spacer(Modifier.weight(1f))
                FormatItemContent(item, model, ribbon = false)
            }
        }
        if (FormatItem.Clear in colors) FormatItemContent(FormatItem.Clear, model, ribbon = false)
        for (tool in model.tools(DocsToolGroup.HOME)) OfficeToolCell(tool, model, ribbon = false)
        Section(model, R.string.office_tool_layout, "layout", model.tools(DocsToolGroup.LAYOUT))
        Section(model, R.string.office_tool_view, "view", model.viewOptions)
    }
}

/**
 * Table, Photo, Camera (where there is one), Files and Page Break. The pickers are the screen's (model.pictureRequest). A
 * cell holds paragraphs only (SPEC.md "Table editing" 1), so all of them are disabled while a cell is focused. The Table
 * tab's commands show first while the caret is in a table (the ribbon has them as its Table tab): they are what the caret's
 * place calls for, and the list below is long.
 */
@Composable
private fun Insert(model: OfficeEditorModel) {
    val camera = rememberHasCamera()
    Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
        if (model.tableTabAvailable) {
            Title(R.string.office_table, Modifier.testTag("office.insert.table"))
            Items(model, formatGroups(RibbonTab.TABLE, model).flatten())
            Title(R.string.office_format_insert, Modifier.padding(top = SenkoSpace.s8))
        }
        Items(model, formatGroups(RibbonTab.INSERT, model, camera).flatten())
    }
}

/** The fonts, sizes and swatches iOS offers (OfficeFormatControls.swift); null is Default / Automatic / None. */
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
