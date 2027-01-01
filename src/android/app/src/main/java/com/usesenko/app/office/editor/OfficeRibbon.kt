package com.usesenko.app.office.editor

import androidx.compose.material3.MaterialTheme
import androidx.compose.foundation.background
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.Text
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.semantics.CollectionInfo
import androidx.compose.ui.semantics.CollectionItemInfo
import androidx.compose.ui.semantics.collectionInfo
import androidx.compose.ui.semantics.collectionItemInfo
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.VerticalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.SubcomposeLayout
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import com.usesenko.app.BuildConfig
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.components.SenkoToolButton
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.office.core.OfficeRibbonFit

/** The ribbon's tabs (SPEC "Wide layout, ribbon, shortcuts and pointer" 5); [TABLE] only while a cell is focused. iOS mirror: OfficeRibbon.Tab. */
internal enum class RibbonTab { HOME, INSERT, STYLES, LAYOUT, REVIEW, VIEW, TABLE,
    /** The tools of what the caret is in or has selected: a chart, a diagram, a form field, a header or footer, WordArt. */
    CONTEXT }

private val Rule: Color @Composable @ReadOnlyComposable get() = OfficeChrome.rule

/** A ribbon tab's label and tag; [context]: the contextual tab's own title. */
private fun ribbonTab(tab: RibbonTab, context: Int): Pair<Int, String> = when (tab) {
    RibbonTab.HOME -> R.string.office_format_home to "office.ribbon.tab.home"
    RibbonTab.INSERT -> R.string.office_format_insert to "office.ribbon.tab.insert"
    RibbonTab.STYLES -> R.string.office_format_styles to "office.ribbon.tab.styles"
    RibbonTab.LAYOUT -> R.string.office_tool_layout to "office.ribbon.tab.layout"
    RibbonTab.REVIEW -> R.string.office_tool_review to "office.ribbon.tab.review"
    RibbonTab.VIEW -> R.string.office_tool_view to "office.ribbon.tab.view"
    RibbonTab.TABLE -> R.string.office_table to "office.ribbon.tab.table"
    RibbonTab.CONTEXT -> context to "office.ribbon.tab.context"
}

/**
 * The page view's ribbon (SPEC "Wide layout…" 5; plan rulings 6–8): the format sheet's tabs (plus
 * Table in a cell), then the open tab's controls in one 56 dp row, in the sheet's order and groups
 * ([formatGroups], the same [FormatItemContent] as the sheet). What doesn't fit goes into More (⋯)
 * as [OfficeRibbonFit] decides: whole groups from the end, then the first group's items. When the
 * cell goes with Table selected, Home is selected. iOS mirror: OfficeRibbon.
 */
@Composable
internal fun OfficeRibbon(model: OfficeEditorModel, tab: RibbonTab, onTab: (RibbonTab) -> Unit, modifier: Modifier = Modifier,
    /** At the tab row's end, on every tab (Ask Senko). */
    trailing: @Composable () -> Unit = {},
) {
    val inCell = model.tableTabAvailable
    val context = model.contextTitle
    val gone = (!inCell && tab == RibbonTab.TABLE) || (context == 0 && tab == RibbonTab.CONTEXT)
    LaunchedEffect(gone) { if (gone) onTab(RibbonTab.HOME) }
    // The contextual tab comes forward when its subject is picked (a chart tapped, a header opened).
    LaunchedEffect(context) { if (context != 0) onTab(RibbonTab.CONTEXT) }
    val shown = if (gone) RibbonTab.HOME else tab
    val tabs = listOfNotNull(RibbonTab.HOME, RibbonTab.INSERT, RibbonTab.STYLES, RibbonTab.LAYOUT, RibbonTab.REVIEW, RibbonTab.VIEW,
        RibbonTab.TABLE.takeIf { inCell }, RibbonTab.CONTEXT.takeIf { context != 0 })
    val camera = rememberHasCamera()
    Column(modifier.fillMaxWidth().background(OfficeChrome.bar).testTag("office.ribbon")) {
        // The tabs scroll when the window is too narrow for them all (a long language, the contextual tab). The chosen
        // one comes into view (the first at the start, the last at the end, the others between), and so does a tab
        // that has just appeared at the end (Table, the contextual tab).
        val tabScroll = rememberScrollState()
        val chosen = tabs.indexOf(shown)
        var count by remember { mutableStateOf(tabs.size) }
        LaunchedEffect(chosen, tabs.size, tabScroll.maxValue) {
            val grew = tabs.size > count
            count = tabs.size
            if (tabScroll.maxValue <= 0 || tabs.size < 2) return@LaunchedEffect
            tabScroll.animateScrollTo(if (grew) tabScroll.maxValue else tabScroll.maxValue * chosen.coerceAtLeast(0) / (tabs.size - 1))
        }
        Row(Modifier.fillMaxWidth().padding(end = SenkoSpace.s8), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f).horizontalScroll(tabScroll)) {
                OfficeRibbonTabs(tabs.indexOf(shown), { onTab(tabs[it]) }, tabs.map { ribbonTab(it, context) })
            }
            trailing()
        }
        RibbonRow(model, formatGroups(shown, model, camera), Modifier.fillMaxWidth().height(RIBBON_ROW_HEIGHT))
        HorizontalDivider(color = Rule)
    }
}

private val RIBBON_ROW_HEIGHT = 56.dp
/**
 * The tab row: each tab's touch target is the whole row, for the 48 dp minimum. (A 44 dp row with 48 dp
 * targets reaching over its edges, by requiredHeight, stalled the window for seconds on every resize.)
 */
private val TAB_ROW_HEIGHT = 48.dp
private val TAB_UNDERLINE = 3.dp
/** [OfficeRibbonTabs]' lead before the first tab and each title's padding on either side (Slides' strip reveals a tab from these). */
internal val TAB_LEAD = 8.dp
internal val TAB_PADDING = 16.dp

/**
 * The ribbon's tabs, drawn as Word's ribbon draws them: plain text tabs from the page's left edge, the
 * selected one in the accent color over a 3 dp accent underline, the others in the secondary color.
 * No pill, border or fill (the phone format sheet keeps its segmented [Tabs]). Still a group of tabs for
 * TalkBack: role Tab, the selected state, and "1 of 3". Shared by Docs and the Sheets ribbon ([groupTag] names
 * the row); the colours come from [LocalOfficeFormatPalette] (Docs': its accent and secondary).
 */
@Composable
internal fun OfficeRibbonTabs(tab: Int, onTab: (Int) -> Unit, tabs: List<Pair<Int, String>>, groupTag: String = "office.ribbon.tab") {
    val labels = tabs.map { stringResource(it.first) }
    val palette = LocalOfficeFormatPalette.current
    Row(
        Modifier.padding(start = TAB_LEAD).height(TAB_ROW_HEIGHT).testTag(groupTag).selectableGroup()
            .semantics { collectionInfo = CollectionInfo(rowCount = 1, columnCount = labels.size) },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        labels.forEachIndexed { index, label ->
            val selected = tab == index
            Box(
                Modifier.fillMaxHeight()
                    .selectable(selected = selected, role = Role.Tab, onClick = { onTab(index) }).hand()
                    .semantics { collectionItemInfo = CollectionItemInfo(0, 1, index, 1) }
                    .drawBehind {
                        if (!selected) return@drawBehind
                        val bottom = size.height
                        val inset = 8.dp.toPx()
                        drawRect(palette.accent, Offset(inset, bottom - TAB_UNDERLINE.toPx()), Size(size.width - 2 * inset, TAB_UNDERLINE.toPx()))
                    }
                    .padding(horizontal = TAB_PADDING).testTag(tabs[index].second),
                contentAlignment = Alignment.Center,
            ) {
                Text(label, maxLines = 1, softWrap = false, color = if (selected) palette.accent else palette.secondary,
                    // `body` emphasis through Material's body style, which keeps its letter spacing: the tab widths the
                    // Slides strip and its fit test measure (SlidesRibbon, SlidesControlsTest) come from this style.
                    style = SenkoType.emphasis(MaterialTheme.typography.bodyLarge))
            }
        }
    }
}

/**
 * The open tab's [groups] in one row: each item measured at its own width, [OfficeRibbonFit.fit]
 * choosing what shows, a divider between groups (8 dp either side, OfficeRibbonFit.GROUP_GAP in all)
 * and More at the end. Items that don't show are composed but never placed, so they are neither
 * drawn nor read by TalkBack; More composes them again in its menu.
 */
@Composable
private fun RibbonRow(model: OfficeEditorModel, groups: List<List<FormatItem>>, modifier: Modifier) =
    OfficeRibbonRow(groups.map { group -> group.map { item -> RibbonEntry("$item") { FormatItemContent(item, model, ribbon = true) } } }, modifier)

/** One control of a ribbon row: a [key] stable across compositions (its slot), and the control itself. */
internal class RibbonEntry(val key: String, val content: @Composable () -> Unit)

/**
 * A ribbon row of [groups] of controls, for any editor (Docs' tabs, the Sheets ribbon): each control measured at
 * its own width, [OfficeRibbonFit.fit] choosing what shows, a divider between groups and More ([moreTag]) at the end
 * holding the rest. Colours from [LocalOfficeFormatPalette].
 */
@Composable
internal fun OfficeRibbonRow(groups: List<List<RibbonEntry>>, modifier: Modifier, moreTag: String = "office.ribbon.more") {
    val rule = LocalOfficeFormatPalette.current.rule
    SubcomposeLayout(modifier.padding(horizontal = OfficeRibbonFit.ROW_PADDING.dp)) { constraints ->
        val loose = Constraints(maxHeight = constraints.maxHeight)
        val measured = groups.mapIndexed { g, group ->
            group.mapIndexed { i, item ->
                subcompose("item $g $i ${item.key}") { item.content() }.map { it.measure(loose) }
            }
        }
        val widths = measured.map { group -> group.map { parts -> (parts.maxOfOrNull { it.width } ?: 0).toDp().value.toDouble() } }
        val fit = OfficeRibbonFit.fit(widths, constraints.maxWidth.toDp().value.toDouble())
        if (BuildConfig.DEBUG) {
            OfficeRibbonProbe.last = fit
            OfficeRibbonProbe.widths = widths
        }
        // What shows: the first fit.groups groups whole, or (none whole) the first fit.items items of the first.
        val shown: List<List<Int>> = if (fit.groups > 0) groups.take(fit.groups).map { it.indices.toList() }
            else listOf((0 until fit.items).toList()).filter { it.isNotEmpty() }
        val hidden: List<List<RibbonEntry>> = if (fit.groups > 0) groups.drop(fit.groups)
            else listOf(groups.first().drop(fit.items)).filter { it.isNotEmpty() } + groups.drop(1)
        val spacing = OfficeRibbonFit.ITEM_SPACING.dp.roundToPx()
        val side = ((OfficeRibbonFit.GROUP_GAP.dp - 1.dp) / 2).roundToPx()
        val dividerCount = maxOf(0, shown.size - 1) + if (fit.more && shown.isNotEmpty()) 1 else 0
        val dividers = (0 until dividerCount).map { k ->
            subcompose("divider $k") { VerticalDivider(color = rule) }.map { it.measure(Constraints.fixed(1.dp.roundToPx(), 32.dp.roundToPx())) }
        }
        val more = if (fit.more) subcompose("more") { RibbonMore(hidden, moreTag) }.map { it.measure(loose) } else emptyList()
        layout(constraints.maxWidth, constraints.maxHeight) {
            var x = 0
            var divider = 0
            fun center(height: Int) = (constraints.maxHeight - height) / 2
            fun gap() {
                x += side
                dividers[divider++].forEach { it.place(x, center(it.height)) }
                x += 1.dp.roundToPx() + side
            }
            shown.forEachIndexed { g, indices ->
                if (g > 0) gap()
                indices.forEachIndexed { n, i ->
                    if (n > 0) x += spacing
                    val parts = measured[g][i]
                    parts.forEach { it.place(x, center(it.height)) }
                    x += parts.maxOfOrNull { it.width } ?: 0
                }
            }
            if (more.isNotEmpty()) {
                if (shown.isNotEmpty()) gap()
                more.forEach { it.place(x, center(it.height)) }
            }
        }
    }
}

/** More (⋯): the controls that don't fit in the row, group by group, in the ribbon's style. */
@OptIn(ExperimentalLayoutApi::class, ExperimentalComposeUiApi::class)
@Composable
private fun RibbonMore(hidden: List<List<RibbonEntry>>, tag: String) {
    val palette = LocalOfficeFormatPalette.current
    var open by remember { mutableStateOf(false) }
    val label = stringResource(R.string.office_more)
    val state = stringResource(if (open) R.string.office_expanded else R.string.office_collapsed)
    Box {
        // A 44 dp tool (OfficeRibbonFit.MORE_WIDTH), read as a drop-down list.
        SenkoToolButton(Icons.Outlined.MoreHoriz, label, null, { open = true }, filled = false,
            modifier = Modifier.testTag(tag).semantics { role = Role.DropdownList; stateDescription = state })
        SenkoMenu(
            open, { open = false },
            // The menu is a window of its own: its tags are exposed there too.
            modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("$tag.menu"), minWidth = MENU_MIN_WIDTH,
        ) {
            hidden.forEachIndexed { index, group ->
                if (index > 0) SenkoMenuDivider()
                FlowRow(
                    Modifier.widthIn(max = 360.dp).padding(horizontal = 12.dp, vertical = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(OfficeRibbonFit.ITEM_SPACING.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    for (item in group) item.content()
                }
            }
        }
    }
}

/**
 * Test seam, debug builds only: the fit the ribbon last chose (OfficeRibbonFit.fit), so the
 * instrumented tests read what shows instead of guessing it. Release builds never write it.
 */
internal object OfficeRibbonProbe {
    @Volatile var last: OfficeRibbonFit.Fit? = null

    /** The item widths (dp) the ribbon last measured, per group. */
    @Volatile var widths: List<List<Double>> = emptyList()
}
