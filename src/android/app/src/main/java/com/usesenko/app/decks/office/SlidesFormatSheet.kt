package com.usesenko.app.decks.office

import androidx.compose.foundation.shape.CircleShape
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoPanelTabs
import com.usesenko.app.ui.theme.LocalSenkoPalette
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
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Redo
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SheetState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CollectionInfo
import androidx.compose.ui.semantics.CollectionItemInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.collectionInfo
import androidx.compose.ui.semantics.collectionItemInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.decks.DeckModel
import com.usesenko.app.decks.office.SlideRibbon.Tool
import com.usesenko.app.office.editor.LocalOfficeFormatPalette
import com.usesenko.app.office.editor.hand
import kotlinx.coroutines.launch
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.roundToInt

/** The open Aa tab's tab group tag (each pill is `slides.format.tab.<tab>`). */
private const val TABS_TAG = "slides.format.tab"

/** The share of the window's height the Aa sheet's rows may take before they scroll (Sheets' FORMAT_CONTENT_SHARE). */
private const val FORMAT_CONTENT_SHARE = 0.5f

/**
 * Closes a modal sheet and then hands off: [state] hides (the sheet has gone from the screen), [onDismiss] runs (the
 * host drops the sheet), then the hand-off, so the host presents the next thing with nothing in its way. One close at a
 * time: a second request while closing is dropped (a tile's form hand-off followed by its grid dismiss). A hide that is
 * cancelled (the sheet left the composition, a drag took over) runs neither: the sheet may still be up, or is gone
 * without this close. The guard resets either way.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun rememberCloseThen(state: SheetState, onDismiss: () -> Unit): (() -> Unit) -> Unit {
    val scope = rememberCoroutineScope()
    val dismiss by rememberUpdatedState(onDismiss)
    val closing = remember { AtomicBoolean(false) }
    return remember(state, scope) {
        { then ->
            if (closing.compareAndSet(false, true)) scope.launch {
                try { state.hide() } finally { closing.set(false) }
                dismiss()
                then()
            }
        }
    }
}

/**
 * The router a sheet gives its controls: every hand-off (form, More Tools, importer, review, an editor) goes through
 * [closeThen], so the sheet has gone before the screen's router presents anything (one presentation at a time).
 * [closeOnPick]: the + grid also closes after an insert (`dismiss`, called once a gallery, table or insert command
 * succeeded); the Aa sheet stays open for more formatting, so its `dismiss` does nothing (iOS: the Aa sheet's
 * SlidesRouting keeps the default no-op dismiss).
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
 * each word has 6 dp on either side. This mirrors SenkoPanelTabs' private geometry; SlidesFormatSheetTest
 * `tabsFitFollowsTheSharedTabs` renders the shared tabs at this function's threshold and fails if the two drift.
 * [words] are the labels' measured widths in px.
 */
internal fun slidesTabsFit(labels: List<String>, words: List<Int>, width: Dp, density: Density): Boolean = with(density) {
    val room = (width - (labels.size + 1).dp).toPx()
    val total = labels.sumOf { it.length + 4 }.toFloat()
    labels.indices.all { i -> words[i] + 12.dp.toPx() <= room * (labels[i].length + 4) / total }
}

/**
 * The Aa content: the header (Undo, Redo, Close; no Draft with Senko) with pill tabs from the selection, the open
 * tab's rows of Slides controls, then More Tools. A tab the selection no longer has falls back to the first.
 */
@Composable
private fun SlidesFormatContent(
    model: DeckModel, tab: SlidesFormatTab, onTab: (SlidesFormatTab) -> Unit, onClose: () -> Unit, showClose: Boolean, panel: Boolean,
) {
    val tabs = model.selectionFormat.phoneTabs
    val shown = SlidesFormatTab.resolve(tab, tabs)
    LaunchedEffect(shown, tab) { if (shown != tab) onTab(shown) }
    val group = SlideRibbon.moreToolsGroup(shown, model.selectionFormat.kind)
    val maxContent = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.height.toDp() } * FORMAT_CONTENT_SHARE
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
        SlidesFormatHeader(model, tabs, shown, onTab, onClose, showClose)
        Spacer(Modifier.size(12.dp))
        Column(
            (if (panel) Modifier.weight(1f, fill = false) else Modifier.heightIn(max = maxContent).navigationBarsPadding().imePadding())
                .verticalScroll(rememberScrollState()).padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            for (row in SlideRibbon.phoneRows(shown)) {
                val lines = SlideRibbon.sheetLines(row)
                for (line in lines) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        for (tool in line) {
                            val wide = tool.width > SlideRibbon.MENU
                            Box(if (wide) Modifier.weight(tool.width.toFloat()) else Modifier) {
                                SlidesToolView(model, tool, SlidesToolStyle.SHEET, "slides.format", group)
                            }
                        }
                    }
                }
            }
            SlidesToolView(model, Tool.MORE_TOOLS, SlidesToolStyle.SHEET, "slides.format", group)
        }
    }
}

/**
 * FormatHeader's rule (SheetFormatUi.kt): the tabs beside the buttons from 360 dp when their words fit, else under
 * them; and when even a full line can't hold every word (large text, long words), the pills wrap onto more lines so
 * every tab stays on screen (never scrolled or cut out of view).
 */
@Composable
private fun SlidesFormatHeader(
    model: DeckModel, tabs: List<SlidesFormatTab>, shown: SlidesFormatTab, onTab: (SlidesFormatTab) -> Unit, onClose: () -> Unit, showClose: Boolean,
) {
    val labels = tabs.map { stringResource(SlidesWords.phoneTab(it)) }
    val measurer = rememberTextMeasurer()
    val style = MaterialTheme.typography.labelLarge
    val density = LocalDensity.current
    val words = remember(labels, style, density) { labels.map { measurer.measure(it, style, maxLines = 1, softWrap = false).size.width } }
    fun fits(width: Dp): Boolean = slidesTabsFit(labels, words, width, density)
    val pills = tabs.mapIndexed { i, tab -> labels[i] to tab.testTag }
    val index = tabs.indexOf(shown)
    val buttons = (if (showClose) 3 else 2) * 48
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val width = maxWidth
        if (width >= 360.dp && fits(width - buttons.dp - SenkoSpace.s8)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                SenkoPanelTabs(index, { onTab(tabs[it]) }, pills, TABS_TAG, Modifier.weight(1f))
                Spacer(Modifier.width(SenkoSpace.s8))
                SlidesHeaderButtons(model, onClose, showClose)
            }
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) { SlidesHeaderButtons(model, onClose, showClose) }
                if (fits(width)) SenkoPanelTabs(index, { onTab(tabs[it]) }, pills, TABS_TAG, Modifier.fillMaxWidth())
                else WrappingTabs(labels, tabs, shown, onTab)
            }
        }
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

@Composable
private fun SlidesHeaderButtons(model: DeckModel, onClose: () -> Unit, showClose: Boolean) {
    SenkoIconButton(Icons.AutoMirrored.Outlined.Undo, stringResource(R.string.office_undo), { model.command("edit.undo") }, selected = null,
        enabled = model.enabled("edit.undo"), modifier = Modifier.hand().testTag("slides.format.undo"))
    SenkoIconButton(Icons.AutoMirrored.Outlined.Redo, stringResource(R.string.office_redo), { model.command("edit.redo") }, selected = null,
        enabled = model.enabled("edit.redo"), modifier = Modifier.hand().testTag("slides.format.redo"))
    if (showClose) SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.office_close), onClose, selected = null,
        modifier = Modifier.hand().testTag("slides.format.close"))
}

/**
 * Phones: Aa as a bottom sheet over the canvas (SheetFormatSheet's sheet: no partial state, a light scrim, its own
 * window's tags). Close and every hand-off (a form, More Tools, an importer, review, Edit Text / Edit Cells) hide the
 * sheet and call [onDismiss] first; the screen's router gets the hand-off after ([handOffFirst], one presentation at
 * a time). A gallery pick keeps it open for more formatting. iOS twin: SlidesFormatSheet (presentation .sheet).
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalComposeUiApi::class)
@Composable
fun SlidesFormatSheet(model: DeckModel, tab: SlidesFormatTab, onTab: (SlidesFormatTab) -> Unit, onDismiss: () -> Unit) {
    val palette = slidesFormatPalette()
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val closeThen = rememberCloseThen(state, onDismiss)
    val router = LocalSlidesRouter.current
    val routed = remember(router, closeThen) { handOffFirst(router, closeThen, closeOnPick = false) }
    ModalBottomSheet(
        onDismissRequest = onDismiss, sheetState = state,
        containerColor = palette.surface, contentColor = palette.ink, scrimColor = LocalSenkoPalette.current.scrim,
        // The sheet is a window of its own: its tags are exposed there too.
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("slides.format.sheet"),
    ) {
        CompositionLocalProvider(LocalOfficeFormatPalette provides palette, LocalContentColor provides palette.ink, LocalSlidesRouter provides routed) {
            SlidesFormatContent(model, tab, onTab, { closeThen {} }, showClose = true, panel = false)
        }
    }
}

/**
 * Phone landscape: Aa as the 320 dp side panel beside the canvas; the hinge's second pane hosts it without Close.
 * Nothing covers the canvas, so Edit Text / Edit Cells start the editor at once. iOS twin: SlidesFormatSheet (.panel).
 */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
fun SlidesFormatPanel(
    model: DeckModel, tab: SlidesFormatTab, onTab: (SlidesFormatTab) -> Unit, onDismiss: () -> Unit, modifier: Modifier = Modifier, showClose: Boolean = true,
) {
    val palette = slidesFormatPalette()
    CompositionLocalProvider(LocalOfficeFormatPalette provides palette, LocalContentColor provides palette.ink) {
        Surface(color = palette.surface, contentColor = palette.ink, modifier = modifier.semantics { testTagsAsResourceId = true }.testTag("slides.format.panel")) {
            Column(Modifier.padding(top = 12.dp)) { SlidesFormatContent(model, tab, onTab, onDismiss, showClose, panel = true) }
        }
    }
}

/**
 * The + grid (spec §4.3): the Insert tab's tiles, then More Tools. Every insert closes it once it succeeded; a form,
 * importer, More Tools or editor hand-off hides it, calls [onDismiss], and only then reaches the screen's router, so
 * the screen presents the next thing after the grid has gone. iOS twin: SlidesInsertGrid.
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalComposeUiApi::class)
@Composable
fun SlidesInsertGrid(model: DeckModel, onDismiss: () -> Unit) {
    val palette = slidesFormatPalette()
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val closeThen = rememberCloseThen(state, onDismiss)
    val router = LocalSlidesRouter.current
    val routed = remember(router, closeThen) { handOffFirst(router, closeThen, closeOnPick = true) }
    ModalBottomSheet(
        onDismissRequest = onDismiss, sheetState = state, containerColor = palette.surface, contentColor = palette.ink,
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("slides.insert"),
    ) {
        CompositionLocalProvider(LocalOfficeFormatPalette provides palette, LocalContentColor provides palette.ink, LocalSlidesRouter provides routed) {
            SlidesInsertContent(model, Modifier.padding(horizontal = 16.dp).navigationBarsPadding()) { closeThen {} }
        }
    }
}

/**
 * The + grid inline in the hinge's second pane (plan ruling 10: nothing spans the hinge): the same tiles, closed the
 * same way (an insert that succeeded, Close, or a hand-off, which clears [onDismiss] before the router presents).
 */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
fun SlidesInsertPanel(model: DeckModel, onDismiss: () -> Unit, modifier: Modifier = Modifier) {
    val palette = slidesFormatPalette()
    val router = LocalSlidesRouter.current
    val dismiss by rememberUpdatedState(onDismiss)
    val routed = remember(router) { handOffFirst(router, { then -> dismiss(); then() }, closeOnPick = true) }
    CompositionLocalProvider(LocalOfficeFormatPalette provides palette, LocalContentColor provides palette.ink, LocalSlidesRouter provides routed) {
        Surface(color = palette.surface, contentColor = palette.ink, modifier = modifier.semantics { testTagsAsResourceId = true }.testTag("slides.insert")) {
            SlidesInsertContent(model, Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) { dismiss() }
        }
    }
}

/** The + grid's title, Close and tiles (the Insert tab's, then More Tools). */
@Composable
private fun SlidesInsertContent(model: DeckModel, modifier: Modifier, onClose: () -> Unit) {
    Column(modifier) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.office_format_insert), style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
            SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.office_close), onClose, selected = null, modifier = Modifier.hand().testTag("slides.insert.close"))
        }
        LazyVerticalGrid(
            GridCells.Adaptive(104.dp), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp),
            contentPadding = PaddingValues(top = 8.dp, bottom = 24.dp), modifier = Modifier.testTag("slides.insert.grid"),
        ) {
            items(SlideRibbon.INSERT_GRID) { tool ->
                SlidesToolView(model, tool, SlidesToolStyle.GRID, "slides.insert", SlideRibbon.moreToolsGroup(SlideRibbon.Tab.INSERT))
            }
        }
    }
}
