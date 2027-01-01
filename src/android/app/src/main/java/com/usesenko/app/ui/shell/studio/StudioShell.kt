package com.usesenko.app.ui.shell.studio

import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.VerticalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.Placeable
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.components.SenkoToolStrip
import com.usesenko.app.ui.components.SenkoToolStripAxis
import com.usesenko.app.ui.components.SenkoToolStripItem
import com.usesenko.app.ui.components.SenkoToolStripMetrics
import com.usesenko.app.ui.shell.ShellAskForm
import com.usesenko.app.ui.shell.ShellBar
import com.usesenko.app.ui.shell.ShellCommands
import com.usesenko.app.ui.shell.ShellDocument
import com.usesenko.app.ui.shell.ShellIds
import com.usesenko.app.ui.shell.ShellMenu
import com.usesenko.app.ui.shell.ShellMenuState
import com.usesenko.app.ui.shell.ShellSystemBars
import com.usesenko.app.ui.shell.ShellTopForm
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoMotion
import kotlin.math.roundToInt

/**
 * An editor's tools or modes: the strip's [items] and, where they differ, the wide column's. [label] and [tag] are the
 * strip's own; [covered]: a sheet of the app's is over the strip, which steps aside under it and keeps its room. Back is
 * that sheet's then, and leaves a panel under it open.
 */
class StudioTools(
    val items: List<SenkoToolStripItem>,
    val label: String,
    val tag: String,
    val column: List<SenkoToolStripItem> = items,
    val covered: Boolean = false,
)

/** What an app says about its zones' sizes. */
data class StudioSizes(
    /** What a panel leaves the stage. */
    val stageLeast: Dp = 0.dp,
    /** A stage that has a greatest height (a monitor): the workspace gets the rest. Null: the workspace is as tall as its content, up to half. */
    val stageMost: Dp? = null,
    /** What the workspace keeps beside a stage that has a greatest height. */
    val workspaceLeast: Dp = 0.dp,
    val inspectorWidth: Dp = StudioShellMetrics.inspector,
    /** Wide: the workspace runs under the stage and the inspector (Videos). */
    val workspaceUnderInspector: Boolean = false,
    /** Landscape: the stage column's width. Null: half of the room beside the rail. */
    val landscapeStageWidth: Dp? = null,
    /** Wide on a book fold: where the title ends, from the shell's start, so it keeps to the side before the fold. */
    val titleEnd: Dp? = null,
    /** Wide: the workspace and the inspector are the editor's ground, not a surface, and so is what runs on under the navigation bar (Code). */
    val groundFoot: Boolean = false,
)

/**
 * The Studio app shell (docs/design/senko-style.md, "Studio app shell"): the frame around a Photos, Videos or Code editor.
 * The app fills the slots, says which [form] to draw, and draws no bars, tool tiles or menu of its own; the shell has no
 * per-app switches and never works out a form. An empty slot takes no room and has no hairline.
 *
 * Every form is one layout with the zones side by side in it, so the stage and the workspace keep their state when the
 * window folds, unfolds or turns. The workspace and the context bar stay alive behind a panel that takes their place.
 *
 * [insets] are the window's around the shell: the surfaces that touch an edge run on under it. [over] is drawn over
 * everything under the bar (Ask Senko's panel, which the app reports in `commands.askOpen`). iOS twin:
 * SenkoShell/Studio/StudioShell.swift.
 */
@Composable
fun StudioShell(
    form: StudioForm,
    document: ShellDocument,
    commands: ShellCommands,
    menu: ShellMenu,
    menuState: ShellMenuState,
    ids: ShellIds,
    tools: StudioTools,
    modifier: Modifier = Modifier,
    panel: StudioPanel? = null,
    sizes: StudioSizes = StudioSizes(),
    stageBarAbove: Boolean = false,
    keyboardUp: Boolean = false,
    insets: PaddingValues = WindowInsets.systemBars.union(WindowInsets.displayCutout).asPaddingValues(),
    notice: (@Composable () -> Unit)? = null,
    stageBar: (@Composable () -> Unit)? = null,
    workspace: (@Composable () -> Unit)? = null,
    contextBar: (@Composable () -> Unit)? = null,
    columnFoot: (@Composable () -> Unit)? = null,
    leadingPane: (@Composable () -> Unit)? = null,
    inspector: (@Composable () -> Unit)? = null,
    over: @Composable BoxScope.() -> Unit = {},
    stage: @Composable BoxScope.() -> Unit,
) {
    ShellSystemBars()
    val colors = MaterialTheme.colorScheme
    val direction = LocalLayoutDirection.current
    val place = StudioShellRules.tools(form)
    val inPlace = panel?.takeIf { StudioShellRules.panel(form) == StudioPanelPlace.InPlace }
    val topForm = StudioShellRules.top(form)
    // While a sheet of the app's covers the strip the keyboard is that sheet's: no zone moves behind it.
    val typing = keyboardUp && !tools.covered
    val foot = if (typing) 0.dp else insets.calculateBottomPadding()
    val sides = Modifier.padding(start = insets.calculateStartPadding(direction), end = insets.calculateEndPadding(direction))
    // The bar's height: a half-open fold is measured from the shell's top edge. The bar is measured before the zones are.
    var barHeight by remember { mutableIntStateOf(0) }
    Column(modifier.fillMaxSize().background(colors.background)) {
        ShellBar(topForm, document, commands, ids, if (topForm == ShellTopForm.Wide) ShellAskForm.Pill else ShellAskForm.Button, menu, menuState,
            Modifier.layout { bar, constraints ->
                val placed = bar.measure(constraints)
                barHeight = placed.height
                layout(placed.width, placed.height) { placed.place(0, 0) }
            }.padding(top = insets.calculateTopPadding()).then(sides), titleEnd = sizes.titleEnd)
        Box(Modifier.weight(1f).fillMaxWidth()) {
            Layout(
                modifier = Modifier.fillMaxSize().then(sides),
                content = {
                    Zone(StudioZone.Notice, notice)
                    Zone(StudioZone.Stage) { Box(Modifier.fillMaxSize().clipToBounds(), content = stage) }
                    Zone(StudioZone.StageBar, stageBar)
                    Zone(StudioZone.Workspace, workspace)
                    if (place == StudioToolsPlace.Strip) Zone(StudioZone.ContextBar, contextBar)
                    if (place == StudioToolsPlace.Column) {
                        Zone(StudioZone.LeadingPane, leadingPane)
                        Zone(StudioZone.Inspector, inspector)
                    }
                    if (inPlace != null) key("panel") { Zone(StudioZone.Panel) { FadeIn { StudioToolPanel(inPlace, closesOnBack = !tools.covered) } } }
                    when (place) {
                        StudioToolsPlace.Strip -> if (StudioShellRules.showsStrip(form, typing) && tools.items.isNotEmpty()) Zone(StudioZone.Tools) {
                            FadeIn {
                                // The strip's surface runs on under the navigation bar.
                                Column(Modifier.background(colors.surfaceContainer).then(if (tools.covered) Modifier.graphicsLayer { alpha = 0f }.clearAndSetSemantics {} else Modifier)) {
                                    SenkoToolStrip(tools.items, tools.label, tools.tag, Modifier.padding(bottom = foot))
                                }
                            }
                        }
                        StudioToolsPlace.Column -> if (tools.column.isNotEmpty()) Zone(StudioZone.Tools) {
                            Row(Modifier.width(SenkoToolStripMetrics.COLUMN.dp).fillMaxHeight().background(colors.surfaceContainer)) {
                                Column(Modifier.weight(1f).padding(bottom = foot)) {
                                    SenkoToolStrip(tools.column, tools.label, tools.tag, Modifier.weight(1f), SenkoToolStripAxis.Column)
                                    columnFoot?.invoke()
                                }
                            }
                        }
                        StudioToolsPlace.Rail -> if (tools.items.isNotEmpty()) Zone(StudioZone.Tools) {
                            Box(Modifier.background(colors.surfaceContainer).padding(bottom = foot)) {
                                SenkoToolStrip(tools.items, tools.label, tools.tag, Modifier.fillMaxHeight(), SenkoToolStripAxis.Rail)
                            }
                        }
                    }
                    // The hairlines at the edge of the workspace and of the inspector.
                    if (workspace != null) Zone(StudioZone.WorkspaceLine) {
                        if (place == StudioToolsPlace.Rail) VerticalDivider(thickness = SenkoBorder.regular, color = colors.outlineVariant)
                        else HorizontalDivider(thickness = SenkoBorder.regular, color = colors.outlineVariant)
                    }
                    // What the workspace, the stage bar and the inspector are drawn on runs on under the navigation bar.
                    if (place == StudioToolsPlace.Column) Zone(StudioZone.Foot) { Box(Modifier.background(if (sizes.groundFoot) colors.background else colors.surfaceContainer)) }
                    if (inspector != null && place == StudioToolsPlace.Column) Zone(StudioZone.InspectorLine) {
                        VerticalDivider(thickness = SenkoBorder.regular, color = colors.outlineVariant)
                    }
                },
            ) { measurables, constraints ->
                val zones = StudioZones(measurables.associateBy { it.layoutId as StudioZone }, constraints.maxWidth, constraints.maxHeight)
                val px = { value: Dp -> value.roundToPx() }
                zones.arrange(form, inPlace?.room, sizes, stageBarAbove, typing, foot = px(foot), barHeight = barHeight, px = px,
                    dp = { value: Float -> value.dp.toPx() })
                layout(constraints.maxWidth, constraints.maxHeight) {
                    for ((placeable, x, y) in zones.placed) placeable.placeRelative(x, y)
                }
            }
            Box(Modifier.fillMaxSize().then(sides), content = over)
        }
    }
}

private enum class StudioZone { Notice, Stage, StageBar, Workspace, ContextBar, LeadingPane, Inspector, Panel, Tools, WorkspaceLine, Foot, InspectorLine }

/** One slot as one part of the layout; an empty one has no size. */
@Composable
private fun Zone(zone: StudioZone, content: (@Composable () -> Unit)?) {
    if (content != null) Box(Modifier.layoutId(zone), propagateMinConstraints = true) { content() }
}

/** In place: it fades and never slides, so no button moves under a finger. */
@Composable
private fun FadeIn(content: @Composable () -> Unit) {
    val reduceMotion = LocalReduceMotion.current
    val alpha = remember { Animatable(if (reduceMotion) 1f else 0f) }
    LaunchedEffect(Unit) { alpha.animateTo(1f, SenkoMotion.tween(SenkoMotion.STANDARD)) }
    Box(Modifier.graphicsLayer { this.alpha = alpha.value }, propagateMinConstraints = true) { content() }
}

/**
 * Puts the zones in their places for a form, in px under the bar. Every bar is measured (they grow with the text) and the
 * stage gets what the other zones leave.
 */
private class StudioZones(private val zones: Map<StudioZone, Measurable>, private val width: Int, private val height: Int) {
    val placed = ArrayList<Triple<Placeable, Int, Int>>()

    private fun measure(zone: StudioZone, constraints: Constraints): Placeable? = zones[zone]?.measure(constraints)
    private fun row(zone: StudioZone, width: Int): Placeable? = measure(zone, Constraints(minWidth = width, maxWidth = width))
    private fun fixed(zone: StudioZone, x: Int, y: Int, width: Int, height: Int) {
        measure(zone, Constraints.fixed(width.coerceAtLeast(0), height.coerceAtLeast(0)))?.let { put(it, x, y) }
    }
    private fun put(placeable: Placeable?, x: Int, y: Int) { if (placeable != null) placed += Triple(placeable, x, y) }

    fun arrange(form: StudioForm, panel: StudioPanelRoom?, sizes: StudioSizes, stageBarAbove: Boolean, keyboardUp: Boolean, foot: Int,
                barHeight: Int, px: (Dp) -> Int, dp: (Float) -> Float) {
        val notice = row(StudioZone.Notice, width)
        put(notice, 0, 0)
        val top = notice?.height ?: 0
        when (form) {
            StudioForm.Compact, is StudioForm.Tabletop -> stack(form as? StudioForm.Tabletop, top, panel, sizes, stageBarAbove, keyboardUp, foot, barHeight, px, dp)
            StudioForm.Wide -> columns(top, sizes, stageBarAbove, foot, px)
            StudioForm.Landscape -> landscape(top, sizes, stageBarAbove, foot, px, dp)
        }
    }

    private fun stack(tabletop: StudioForm.Tabletop?, top: Int, panel: StudioPanelRoom?, sizes: StudioSizes, stageBarAbove: Boolean,
                      keyboardUp: Boolean, foot: Int, barHeight: Int, px: (Dp) -> Int, dp: (Float) -> Float) {
        val bar = row(StudioZone.StageBar, width)
        val above = if (stageBarAbove) bar?.height ?: 0 else 0
        val below = if (stageBarAbove) 0 else bar?.height ?: 0
        val context = row(StudioZone.ContextBar, width)
        val contextHeight = context?.height ?: 0
        val strip = row(StudioZone.Tools, width)
        val bottom = height - (strip?.height ?: foot)
        val typing = dp(StudioShellMetrics.TYPING_PANEL_MIN)
        val replaces = panel == StudioPanelRoom.ReplacesWorkspace
        var stage: Int
        val flatTop: Int
        val work: Int
        val panelMost: Int
        if (tabletop != null) {
            // The upright half is the stage's; a panel has the flat half.
            stage = (dp(tabletop.upper).roundToInt() - barHeight - top - above).coerceAtLeast(0)
            flatTop = dp(tabletop.flatTop).roundToInt() - barHeight
            val area = (bottom - contextHeight - below - flatTop).coerceAtLeast(0)
            work = area
            panelMost = when (panel) {
                null -> 0
                is StudioPanelRoom.FromStage -> StudioShellRules.panelMost(area.toFloat(), dp(panel.limit), keyboardUp, typing).roundToInt()
                StudioPanelRoom.ReplacesWorkspace -> StudioShellRules.panelMost((area + contextHeight).toFloat(), null, keyboardUp, typing).roundToInt()
            }.coerceAtMost((bottom - flatTop).coerceAtLeast(0))
        } else {
            val area = (bottom - contextHeight - below - above - top).coerceAtLeast(0)
            val own = if (sizes.stageMost == null) measure(StudioZone.Workspace, Constraints(width, width, 0, area / 2)) else null
            work = when {
                StudioZone.Workspace !in zones -> 0
                sizes.stageMost == null -> own?.height ?: 0
                else -> StudioShellRules.workspace(area.toFloat(), px(sizes.stageMost).toFloat(), px(sizes.stageLeast).toFloat(),
                    px(sizes.workspaceLeast).toFloat()).roundToInt()
            }
            stage = area - work
            panelMost = when (panel) {
                null -> 0
                is StudioPanelRoom.FromStage ->
                    StudioShellRules.panelMost((stage - px(sizes.stageLeast)).toFloat(), dp(panel.limit), keyboardUp, typing).roundToInt()
                StudioPanelRoom.ReplacesWorkspace -> StudioShellRules.panelMost((work + contextHeight).toFloat(), null, keyboardUp, typing).roundToInt()
            }
            flatTop = -1
            if (own != null && !replaces) put(own, 0, bottom - contextHeight - work)
        }
        val sheet = if (panel == null) null else measure(StudioZone.Panel,
            Constraints(width, width, if (replaces) panelMost else 0, panelMost.coerceAtLeast(0)))
        val panelHeight = sheet?.height ?: 0
        if (tabletop == null) stage = (stage - if (replaces) maxOf(0, panelHeight - work - contextHeight) else panelHeight).coerceAtLeast(0)
        val stageTop = top + above
        val under = if (tabletop == null) stageTop + stage else flatTop
        fixed(StudioZone.Stage, 0, stageTop, width, stage)
        put(bar, 0, if (stageBarAbove) top else under)
        put(sheet, 0, bottom - panelHeight)
        if (!replaces) {
            val end = bottom - panelHeight
            put(context, 0, end - contextHeight)
            val start = under + below
            if (sizes.stageMost != null || tabletop != null) fixed(StudioZone.Workspace, 0, start, width, end - contextHeight - start)
            if (StudioZone.Workspace in zones && end - contextHeight > start) put(row(StudioZone.WorkspaceLine, width), 0, start)
        }
        put(strip, 0, bottom)
    }

    private fun columns(top: Int, sizes: StudioSizes, stageBarAbove: Boolean, foot: Int, px: (Dp) -> Int) {
        val rest = (height - top).coerceAtLeast(0)
        val clear = (rest - foot).coerceAtLeast(0)
        val tools = measure(StudioZone.Tools, Constraints(maxWidth = width, minHeight = rest, maxHeight = rest))
        put(tools, 0, top)
        val pane = measure(StudioZone.LeadingPane, Constraints(maxWidth = width, minHeight = clear, maxHeight = clear))
        val start = (tools?.width ?: 0) + (pane?.width ?: 0)
        val side = if (StudioZone.Inspector in zones) minOf(px(sizes.inspectorWidth), width - start).coerceAtLeast(0) else 0
        val middle = (width - side - start).coerceAtLeast(0)
        val work = stageColumn(start, top, middle, clear, if (sizes.workspaceUnderInspector) middle + side else middle, sizes, stageBarAbove, px)
        // Over the stage, as the inspector is: a divider at either pane's edge is easier to catch than it is wide.
        put(pane, tools?.width ?: 0, top)
        val sideHeight = if (sizes.workspaceUnderInspector && work > 0) clear - work else clear
        fixed(StudioZone.Inspector, width - side, top, side, sideHeight)
        // A stage with nothing under it keeps its own ground down to the edge.
        val surfaced = work > 0 || (!stageBarAbove && StudioZone.StageBar in zones)
        val footStart = if (surfaced) start else width - side
        fixed(StudioZone.Foot, footStart, top + clear, width - footStart, rest - clear)
        val line = if (sizes.workspaceUnderInspector && work > 0) sideHeight else rest
        measure(StudioZone.InspectorLine, Constraints(minHeight = line.coerceAtLeast(0), maxHeight = line.coerceAtLeast(0)))?.let { put(it, width - side, top) }
    }

    private fun landscape(top: Int, sizes: StudioSizes, stageBarAbove: Boolean, foot: Int, px: (Dp) -> Int, dp: (Float) -> Float) {
        val rest = (height - top).coerceAtLeast(0)
        val clear = (rest - foot).coerceAtLeast(0)
        val tools = measure(StudioZone.Tools, Constraints(maxWidth = width, minHeight = rest, maxHeight = rest))
        val rail = tools?.width ?: 0
        put(tools, width - rail, top)
        val room = (width - rail).coerceAtLeast(0)
        val stage = if (StudioZone.Workspace !in zones) room else (sizes.landscapeStageWidth?.let(px) ?: (room / 2)).coerceIn(0, room)
        stageColumn(0, top, stage, clear, null, sizes, stageBarAbove, px)
        fixed(StudioZone.Workspace, stage, top, room - stage, clear)
        measure(StudioZone.WorkspaceLine, Constraints(minHeight = rest, maxHeight = rest))?.let { put(it, stage, top) }
    }

    /** The stage and its bar over a workspace [under] wide (null: it isn't under them). Returns the workspace's height. */
    private fun stageColumn(x: Int, top: Int, wide: Int, tall: Int, under: Int?, sizes: StudioSizes, stageBarAbove: Boolean, px: (Dp) -> Int): Int {
        val bar = row(StudioZone.StageBar, wide)
        val barHeight = bar?.height ?: 0
        val area = (tall - barHeight).coerceAtLeast(0)
        var work = 0
        if (under != null && StudioZone.Workspace in zones) {
            if (sizes.stageMost == null) {
                val own = measure(StudioZone.Workspace, Constraints(under, under, 0, area / 2))
                work = own?.height ?: 0
                put(own, x, top + tall - work)
            } else {
                work = StudioShellRules.workspace(area.toFloat(), px(sizes.stageMost).toFloat(), px(sizes.stageLeast).toFloat(),
                    px(sizes.workspaceLeast).toFloat()).roundToInt()
                fixed(StudioZone.Workspace, x, top + tall - work, under, work)
            }
            if (work > 0) put(row(StudioZone.WorkspaceLine, under), x, top + tall - work)
        }
        val stage = area - work
        put(bar, x, if (stageBarAbove) top else top + stage)
        fixed(StudioZone.Stage, x, if (stageBarAbove) top + barHeight else top, wide, stage)
        return work
    }
}
