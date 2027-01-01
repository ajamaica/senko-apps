package com.usesenko.app.decks.office

import androidx.compose.foundation.shape.CircleShape
import com.usesenko.app.ui.components.SenkoPanelTabs
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoSpace

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CollectionInfo
import androidx.compose.ui.semantics.CollectionItemInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.collectionInfo
import androidx.compose.ui.semantics.collectionItemInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.usesenko.app.decks.DeckModel
import com.usesenko.app.decks.SlidesGroup
import com.usesenko.app.decks.office.SlideRibbon.Tool
import com.usesenko.app.office.editor.LocalOfficeFormatPalette
import com.usesenko.app.office.editor.hand
import kotlin.math.roundToInt

/** Format's tab group (each pill is `slides.format.tab.<tab>`). */
private const val TABS_TAG = "slides.format.tab"

/**
 * The router the tool panel gives its controls while it is in the way (a sheet over the canvas): every hand-off (form, More
 * Tools, importer, review, an editor) goes through [closeThen], so the panel closes before the screen's router presents
 * anything. [closeOnPick]: Insert also closes after an insert (`dismiss`, called once a gallery, table or insert command
 * succeeded); the other groups stay open for more formatting. iOS twin: SlidesRouterAfterPanel.
 */
internal fun handOffFirst(router: SlidesRouter, closeThen: (() -> Unit) -> Unit, closeOnPick: Boolean): SlidesRouter = router.copy(
    form = { control -> closeThen { router.form(control) } },
    moreTools = { group -> closeThen { router.moreTools(group) } },
    importer = { id, media -> closeThen { router.importer(id, media) } },
    review = { kind -> closeThen { router.review(kind) } },
    dismiss = if (closeOnPick) ({ closeThen { router.dismiss() } }) else ({}),
    edit = { begin -> closeThen { router.edit(begin) } },
    sheet = { sheet -> closeThen { router.sheet(sheet) } },
)

/**
 * Whether the shared segmented [Tabs] (OfficeFormatControls.kt) show every word whole in [width]: each segment is
 * weighted by `length + 4`, the segments share the width less a 1 dp divider between them (and the 1 dp border), and
 * each word has 6 dp on either side. This mirrors SenkoPanelTabs' private geometry; SlidesPanelTest
 * `tabsFitFollowsTheSharedTabs` renders the shared tabs at this function's threshold and fails if the two drift.
 * [words] are the labels' measured widths in px.
 */
internal fun slidesTabsFit(labels: List<String>, words: List<Int>, width: Dp, density: Density): Boolean = with(density) {
    val room = (width - (labels.size + 1).dp).toPx()
    val total = labels.sumOf { it.length + 4 }.toFloat()
    labels.indices.all { i -> words[i] + 12.dp.toPx() <= room * (labels[i].length + 4) / total }
}

/** Format's tabs for the selection; Design and Animate are groups of their own. */
internal val SlideSelectionFormat.formatTabs: List<SlidesFormatTab>
    get() = phoneTabs.filter { it != SlidesFormatTab.DESIGN && it != SlidesFormatTab.ANIMATE }

/**
 * The body of Slides' tool panel for one of its groups; the shell draws the header and presents it. Format has the
 * selection's own tabs ([tab] is the one kept), Insert its tiles, Design and Animate their rows; More Tools ends each.
 * [onClose], while the panel is in the way of what its tools open, closes it first. iOS twin: SlidesPanel.swift.
 */
@Composable
internal fun SlidesPanel(model: DeckModel, group: String, tab: SlidesFormatTab, onTab: (SlidesFormatTab) -> Unit, onClose: (() -> Unit)?) {
    val palette = slidesFormatPalette()
    val router = LocalSlidesRouter.current
    val close by rememberUpdatedState(onClose)
    val routed = remember(router, group, onClose != null) {
        if (onClose == null) router else handOffFirst(router, { then -> close?.invoke(); then() }, closeOnPick = group == SlidesGroup.INSERT)
    }
    CompositionLocalProvider(LocalOfficeFormatPalette provides palette, LocalContentColor provides palette.ink, LocalSlidesRouter provides routed) {
        if (group == SlidesGroup.INSERT) Insert(model)
        else {
            val tabs = model.selectionFormat.formatTabs
            val shown = when (group) {
                SlidesGroup.DESIGN -> SlidesFormatTab.DESIGN
                SlidesGroup.ANIMATE -> SlidesFormatTab.ANIMATE
                else -> SlidesFormatTab.resolve(tab, tabs)
            }
            Column(Modifier.fillMaxSize().testTag("slides.format.sheet")) {
                if (group == SlidesGroup.FORMAT && tabs.size > 1) FormatTabs(tabs, shown, onTab)
                // Each tab starts at its top.
                key(shown) { Tools(model, shown) }
            }
        }
    }
}

/** A tab's rows of Slides controls, then More Tools on the tab's catalog group. */
@Composable
private fun Tools(model: DeckModel, shown: SlidesFormatTab) {
    val group = SlideRibbon.moreToolsGroup(shown, model.selectionFormat.kind)
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(start = SenkoSpace.s16, end = SenkoSpace.s16, bottom = SenkoSpace.s24),
        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12),
    ) {
        for (line in SlideRibbon.phoneRows(shown).flatMap(SlideRibbon::sheetLines)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), verticalAlignment = Alignment.CenterVertically) {
                for (tool in line) {
                    Box(if (tool.width > SlideRibbon.MENU) Modifier.weight(tool.width.toFloat()) else Modifier) {
                        SlidesToolView(model, tool, SlidesToolStyle.SHEET, "slides.format", group)
                    }
                }
            }
        }
        SlidesToolView(model, Tool.MORE_TOOLS, SlidesToolStyle.SHEET, "slides.format", group)
    }
}

/**
 * Format's tabs: one row when their words fit whole, else pills that wrap onto more lines, so every tab stays on screen
 * (large text, long words).
 */
@Composable
private fun FormatTabs(tabs: List<SlidesFormatTab>, shown: SlidesFormatTab, onTab: (SlidesFormatTab) -> Unit) {
    val labels = tabs.map { stringResource(SlidesWords.phoneTab(it)) }
    val measurer = rememberTextMeasurer()
    val style = MaterialTheme.typography.labelLarge
    val density = LocalDensity.current
    val words = remember(labels, style, density) { labels.map { measurer.measure(it, style, maxLines = 1, softWrap = false).size.width } }
    BoxWithConstraints(Modifier.fillMaxWidth().padding(start = SenkoSpace.s16, end = SenkoSpace.s16, bottom = SenkoSpace.s12)) {
        if (slidesTabsFit(labels, words, maxWidth, density))
            SenkoPanelTabs(tabs.indexOf(shown), { onTab(tabs[it]) }, tabs.mapIndexed { i, tab -> labels[i] to tab.testTag }, TABS_TAG, Modifier.fillMaxWidth())
        else WrappingTabs(labels, tabs, shown, onTab)
    }
}

/**
 * The tabs as separate pills that wrap onto more lines: the same tab group, roles, tags and look (Material `outline`, ember
 * at `opacity.toneFill`, `labelLarge`) as SenkoPanelTabs, which keeps one row.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun WrappingTabs(labels: List<String>, tabs: List<SlidesFormatTab>, shown: SlidesFormatTab, onTab: (SlidesFormatTab) -> Unit) {
    val colors = MaterialTheme.colorScheme
    // Where each pill landed (its top), so TalkBack hears the real rows and columns once the pills wrap.
    val tops = remember(tabs) { mutableStateMapOf<Int, Int>() }
    val rows = tops.values.distinct().sorted()
    fun row(index: Int) = rows.indexOf(tops[index]).coerceAtLeast(0)
    fun column(index: Int) = (0 until index).count { row(it) == row(index) }
    val columns = tabs.indices.groupBy(::row).values.maxOfOrNull { it.size } ?: tabs.size
    FlowRow(
        Modifier.fillMaxWidth().testTag(TABS_TAG).selectableGroup()
            .semantics { collectionInfo = CollectionInfo(rowCount = rows.size.coerceAtLeast(1), columnCount = columns) },
        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s6),
        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s6),
    ) {
        tabs.forEachIndexed { index, item ->
            val selected = item == shown
            Box(
                Modifier.heightIn(min = SenkoControl.hitArea).clip(CircleShape).border(SenkoBorder.regular, colors.outline, CircleShape)
                    .background(if (selected) colors.primary.copy(alpha = SenkoOpacity.toneFill) else Color.Transparent)
                    .selectable(selected = selected, role = Role.Tab, onClick = { onTab(item) }).hand()
                    .onPlaced { tops[index] = it.positionInParent().y.roundToInt() }
                    .semantics { collectionItemInfo = CollectionItemInfo(row(index), 1, column(index), 1) }
                    .testTag(item.testTag).padding(horizontal = SenkoSpace.s14, vertical = SenkoSpace.s8),
                contentAlignment = Alignment.Center,
            ) {
                Text(labels[index], color = if (selected) colors.primary else colors.onSurface, style = MaterialTheme.typography.labelLarge)
            }
        }
    }
}

/** The Insert tab's tiles, then More Tools. */
@Composable
private fun Insert(model: DeckModel) = LazyVerticalGrid(
    GridCells.Adaptive(104.dp), Modifier.fillMaxSize().testTag("slides.insert"),
    horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s10), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s10),
    contentPadding = PaddingValues(start = SenkoSpace.s16, end = SenkoSpace.s16, bottom = SenkoSpace.s24),
) {
    items(SlideRibbon.INSERT_GRID) { tool ->
        SlidesToolView(model, tool, SlidesToolStyle.GRID, "slides.insert", SlideRibbon.moreToolsGroup(SlideRibbon.Tab.INSERT))
    }
}
