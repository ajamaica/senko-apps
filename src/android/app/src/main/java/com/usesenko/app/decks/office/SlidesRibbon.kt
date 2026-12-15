package com.usesenko.app.decks.office

import com.usesenko.app.ui.components.SenkoMark
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import com.usesenko.app.office.editor.hand
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.rememberTextMeasurer
import kotlinx.coroutines.launch
import androidx.compose.runtime.snapshotFlow
import kotlinx.coroutines.flow.first
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import com.usesenko.app.decks.DeckModel
import com.usesenko.app.office.editor.LocalOfficeFormatPalette
import com.usesenko.app.office.editor.OfficeRibbonRow
import com.usesenko.app.office.editor.OfficeRibbonTabs
import com.usesenko.app.office.editor.RibbonEntry
import com.usesenko.app.office.editor.TAB_LEAD
import com.usesenko.app.office.editor.TAB_PADDING
import com.usesenko.app.ui.editor.panel.AskSenkoWorkingRing
import com.usesenko.app.ui.editor.panel.askSenkoWorking
import com.usesenko.app.ui.editor.panel.askSenkoWorkingState

/**
 * The Slides ribbon (spec §4.1–4.2): the shared tabs, in a strip that scrolls (plan ruling 8; each tab keeps its
 * title's width, so long German or Russian titles are never squeezed), over one OfficeRibbonRow of the open tab's
 * tools; More holds the rest, More Tools last. A context tab shows only with its selection; a saved context tab with
 * no selection shows Home, and a new kind of selection opens its tab (SlideRibbon.nextTab). Video and audio open the
 * catalog's Media group from the Picture tab. iOS twin: SlidesRibbon.swift.
 */
@Composable
fun SlidesRibbon(
    model: DeckModel, tab: SlideRibbon.Tab, onTab: (SlideRibbon.Tab) -> Unit, modifier: Modifier = Modifier,
) {
    val palette = slidesFormatPalette()
    val format = model.selectionFormat
    val tabs = SlideRibbon.tabs(format.context)
    val shown = if (tab in tabs) tab else SlideRibbon.Tab.HOME
    // The selection's context as last seen here, so a change of kind moves the tab once (iOS: onChange(of: context)).
    var seen by remember { mutableStateOf(format.context) }
    LaunchedEffect(format.context) {
        val now = format.context
        if (now != seen) {
            val next = SlideRibbon.nextTab(tab, seen, now)
            seen = now
            if (next != tab) onTab(next)
        }
    }
    val strip = rememberScrollState()
    // Whether the last tab change was a tap on the strip: the tapped tab is on screen, so the strip stays where it is
    // (scrolling it to the start would take a tab near the end out of view under the finger).
    var tapped by remember { mutableStateOf(false) }
    // A context tab is always last: bring the strip's end into view when one is open (and again once the strip has
    // its width); a main tab the selection or the engine chose (Home after the context tab went, a restored tab)
    // brings the start back (iOS: scrollTo "end" / "start"). maxValue is Int.MAX_VALUE until the strip is measured.
    LaunchedEffect(shown) {
        val byTap = tapped
        tapped = false
        val max = snapshotFlow { strip.maxValue }.first { it != Int.MAX_VALUE }
        if (shown.isContext) strip.animateScrollTo(max) else if (!byTap) strip.animateScrollTo(0)
    }
    LaunchedEffect(strip.maxValue) {
        if (shown.isContext && strip.maxValue != Int.MAX_VALUE) strip.scrollTo(strip.maxValue)
    }
    // A tab tapped while part of it is past the strip's edge scrolls just far enough to show it whole. The tabs' spans
    // come from their measured titles and OfficeRibbonTabs' own lead and padding (TAB_LEAD, TAB_PADDING, shared
    // constants; SlidesTabStripTest pins them); the fit test taps a clipped tab on screen and fails if the two drift.
    val measurer = rememberTextMeasurer()
    // The tab's own text style (OfficeRibbonTabs draws its titles in `body` emphasis, Material's body tracking).
    val style = SenkoType.emphasis(MaterialTheme.typography.bodyLarge)
    val labels = tabs.map { stringResource(SlidesWords.tab(it)) }
    val density = LocalDensity.current
    val words = remember(labels, style, density) { labels.map { measurer.measure(it, style, maxLines = 1, softWrap = false).size.width } }
    var viewport by remember { mutableIntStateOf(0) }
    val scope = rememberCoroutineScope()
    fun reveal(index: Int) {
        val (left, right) = with(density) { SlidesTabStrip.span(index, words, TAB_LEAD.roundToPx(), TAB_PADDING.roundToPx()) }
        // 8 dp of the next tab shows beside it, so the tab never sits flush against the edge (and reads as cut).
        val room = with(density) { 8.dp.roundToPx() }
        SlidesTabStrip.scrollToShow(left - room, right + room, strip.value, viewport)?.let { scope.launch { strip.animateScrollTo(it) } }
    }
    CompositionLocalProvider(LocalOfficeFormatPalette provides palette, LocalContentColor provides palette.ink) {
        Surface(color = palette.surface, modifier = modifier.fillMaxWidth().testTag("slides.ribbon")) {
            Column {
                // Home's tab row also holds Ask Senko's pill at its end, as Sheets has it (Ask plan ruling 14).
                Row(Modifier.fillMaxWidth().testTag("slides.ribbon.tabrow"), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f).onSizeChanged { viewport = it.width }.horizontalScroll(strip)) {
                        OfficeRibbonTabs(tabs.indexOf(shown), { index ->
                            // Opening a context tab scrolls to the strip's end (LaunchedEffect(shown)), so only one scroll runs.
                            if (tabs[index] == shown || !tabs[index].isContext) reveal(index)
                            if (tabs[index] != shown) { tapped = true; onTab(tabs[index]) }
                        }, tabs.map { SlidesWords.tab(it) to it.testTag }, groupTag = "slides.ribbon.tabs")
                    }
                    if (shown == SlideRibbon.Tab.HOME) AskSenkoPill(model)
                }
                val group = SlideRibbon.moreToolsGroup(shown, format.kind)
                val groups = SlideRibbon.groups(shown).map { tools ->
                    tools.map { tool -> RibbonEntry("${shown.tag}.${tool.tag}") { SlidesToolView(model, tool, moreGroup = group) } }
                }
                // Large text: the row grows, so two-line labels keep their room.
                val rowHeight = SlidesCaption.rowHeight(LocalDensity.current.fontScale).dp
                OfficeRibbonRow(groups, Modifier.fillMaxWidth().height(rowHeight).testTag("slides.ribbon.tools"), moreTag = "slides.ribbon.more")
                HorizontalDivider(color = palette.rule)
            }
        }
    }
}

/**
 * The ribbon strip's geometry (OfficeRibbonTabs: an 8 dp lead, then each title with 16 dp either side), in px of the
 * scrolled content, and the scroll that shows one tab whole. Pure, so SlidesTabStripTest pins it.
 */
internal object SlidesTabStrip {
    /** The left and right edges of tab [index], given each title's measured width [words]. */
    fun span(index: Int, words: List<Int>, lead: Int, padding: Int): Pair<Int, Int> {
        val left = lead + (0 until index).sumOf { words[it] + 2 * padding }
        return left to left + words[index] + 2 * padding
    }

    /** The scroll value that shows [left]..[right] whole in a [viewport] scrolled to [value], or null when it already shows. */
    fun scrollToShow(left: Int, right: Int, value: Int, viewport: Int): Int? = when {
        left < value -> left
        right > value + viewport -> right - viewport
        else -> null
    }
}

/**
 * Ask Senko on Home beside the tabs, as Sheets has it (Ask plan ruling 14); the tool row keeps its fits. The Senko mark (never
 * a sparkle) grows with the text, capped; it reads as selected while the card is open (task-7 M5).
 */
@Composable
private fun AskSenkoPill(model: DeckModel) {
    val ember = MaterialTheme.colorScheme.primary
    val label = stringResource(com.usesenko.app.R.string.deck_ask)
    val mark = (SenkoIconSize.control * LocalDensity.current.fontScale).coerceAtMost(SenkoIconSize.display)
    // The panel minimized while Senko works: a ring turns around the mark.
    val working = askSenkoWorking(model.askPanel)
    Row(
        Modifier.padding(end = SenkoSpace.s12).heightIn(min = SenkoControl.hitArea).clip(CircleShape).background(ember.copy(alpha = SenkoOpacity.toneFill))
            .clickable(enabled = model.opened) { model.openAsk(withSelection = false) }.hand()
            .semantics(mergeDescendants = true) { role = Role.Button; contentDescription = label; selected = model.askOpen }
            .askSenkoWorkingState(working)
            .padding(horizontal = SenkoSpace.s12).testTag("slides.ribbon.asksenko"),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s6),
    ) {
        AskSenkoWorkingRing(working, ringSize = (mark + SenkoSpace.s10).coerceAtMost(SenkoControl.Circle.diameter), color = ember) {
            SenkoMark(mark, ember)
        }
        Text(label, color = ember, style = SenkoType.emphasis(SenkoType.body), maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
