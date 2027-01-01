package com.usesenko.app.office.shell

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoPanelTabs
import com.usesenko.app.ui.components.detectSettleDrags
import com.usesenko.app.ui.components.senkoDisclosure
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSettle
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.senkoSettleTo
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch

/**
 * The Office app shell's tool panel (docs/design/senko-style.md, "Office app shell"): one panel for all of an editor's tool
 * groups. Its header changes the group without closing and has Close; the editor draws the open group under it.
 * iOS twin: Office/Shell/OfficeToolPanel.swift.
 */
@Composable
internal fun OfficeToolPanel(
    groups: List<OfficeToolGroup>,
    open: String,
    onOpen: (String?) -> Unit,
    modifier: Modifier = Modifier,
    body: @Composable (String) -> Unit,
) = Column(modifier) {
    Row(Modifier.fillMaxWidth().padding(start = SenkoSpace.s16, end = SenkoSpace.s8, bottom = SenkoSpace.s8),
        verticalAlignment = Alignment.CenterVertically) {
        GroupTabs(groups, open, { onOpen(it) }, Modifier.weight(1f))
        Spacer(Modifier.width(SenkoSpace.s8))
        SenkoCloseButton({ onOpen(null) }, Modifier.testTag("office.panel.close"))
    }
    Box(Modifier.weight(1f).fillMaxWidth()) { body(open) }
}

/** The groups' names, each whole: the tabs share the row, and when the names need more than it the row scrolls. */
@Composable
private fun GroupTabs(groups: List<OfficeToolGroup>, open: String, onOpen: (String) -> Unit, modifier: Modifier) {
    val measurer = rememberTextMeasurer()
    val style = MaterialTheme.typography.labelLarge
    val density = LocalDensity.current
    val selected = groups.indexOfFirst { it.id == open }
    BoxWithConstraints(modifier) {
        val needed = remember(groups.map { it.title }, style, density) {
            // SenkoPanelTabs shares its width by the labels' lengths, 4 characters of room each.
            val shares = groups.map { it.title.length + 4f }
            val widest = groups.indices.maxOfOrNull { i ->
                with(density) { measurer.measure(groups[i].title, style, maxLines = 1).size.width.toDp() + TabSides } / shares[i]
            } ?: 0.dp
            widest * shares.sum() + SenkoBorder.regular * groups.size
        }
        val scroll = rememberScrollState()
        LaunchedEffect(selected, scroll.maxValue) {
            if (groups.size > 1 && selected >= 0) scroll.animateScrollTo(scroll.maxValue * selected / (groups.size - 1))
        }
        val width = maxOf(needed, maxWidth)
        Box(Modifier.horizontalScroll(scroll)) {
            SenkoPanelTabs(selected, { onOpen(groups[it].id) }, groups.map { it.title to "office.panel.${it.id}" }, "office.panel.tabs", Modifier.width(width))
        }
    }
}

/**
 * The panel as a sheet inside the editor's window, over its foot: 320 tall or all the [room]. The canvas above stays in
 * use. Dragging the grabber or the header sizes it, and down from 320 closes it, as Back does. [onTop] gets where it
 * rests on screen (px), 0 once it has gone, so the canvas keeps its selection in view.
 */
@Composable
internal fun OfficeToolSheet(
    groups: List<OfficeToolGroup>,
    open: String?,
    onOpen: (String?) -> Unit,
    room: Dp,
    foot: Dp,
    onTop: (Float) -> Unit,
    modifier: Modifier = Modifier,
    body: @Composable (String) -> Unit,
) {
    // The group that was open stays drawn while the sheet leaves.
    val last = remember { arrayOfNulls<String>(1) }
    if (open != null) last[0] = open
    val reduceMotion = LocalReduceMotion.current
    val report by rememberUpdatedState(onTop)
    LaunchedEffect(open == null) { if (open == null) report(0f) }
    BackHandler(enabled = open != null) { onOpen(null) }
    AnimatedVisibility(
        open != null, modifier,
        enter = if (reduceMotion) EnterTransition.None else slideInVertically(SenkoMotion.tween(SenkoMotion.EMPHASIZED)) { it },
        exit = if (reduceMotion) ExitTransition.None else slideOutVertically(SenkoMotion.tween(SenkoMotion.exitOf(SenkoMotion.EMPHASIZED))) { it },
    ) {
        last[0]?.let { PanelSheet(groups, it, open != null, onOpen, room, foot, { top -> report(top) }, body) }
    }
}

@Composable
private fun PanelSheet(
    groups: List<OfficeToolGroup>, open: String, isOpen: Boolean, onOpen: (String?) -> Unit, room: Dp, foot: Dp,
    onTop: (Float) -> Unit, body: @Composable (String) -> Unit,
) {
    val density = LocalDensity.current
    val colors = MaterialTheme.colorScheme
    val reduceMotion = LocalReduceMotion.current
    val scope = rememberCoroutineScope()
    var large by rememberSaveable { mutableStateOf(false) }
    val roomPx = with(density) { room.toPx() }
    val compactPx = with(density) { (OfficeShellMetrics.panelDetent + foot).toPx() }
    val rest = OfficeShellRules.panelHeight(large, compactPx, roomPx)
    val height = remember { Animatable(rest) }
    var dragging by remember { mutableStateOf(false) }
    var finger by remember { mutableFloatStateOf(rest) }
    var velocity by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(rest, dragging) {
        if (!dragging) height.senkoSettleTo(rest, velocity, reduceMotion)
    }
    val pull by rememberUpdatedState { delta: Float ->
        if (!dragging) {
            finger = SenkoSettle.unresisted(height.value, 0f, roomPx)
            dragging = true
        }
        finger += delta
        val pulled = SenkoSettle.resisted(finger, 0f, roomPx).coerceAtLeast(0f)
        scope.launch(start = CoroutineStart.UNDISPATCHED) { height.snapTo(pulled) }
        Unit
    }
    val letGo by rememberUpdatedState { speed: Float ->
        if (dragging) {
            velocity = speed
            when (OfficeShellRules.release(finger, speed, compactPx, roomPx)) {
                OfficeShellRules.PanelRelease.Close -> onOpen(null)
                OfficeShellRules.PanelRelease.Compact -> large = false
                OfficeShellRules.PanelRelease.Large -> large = true
            }
            dragging = false
        }
    }
    val shape = RoundedCornerShape(topStart = SenkoRadius.sheet, topEnd = SenkoRadius.sheet)
    Column(
        Modifier.fillMaxWidth().height(with(density) { height.value.coerceIn(0f, roomPx).toDp() })
            .clip(shape).background(colors.background).border(SenkoBorder.regular, colors.outlineVariant, shape)
            // A touch on the panel never reaches the canvas under it.
            .pointerInput(Unit) { awaitPointerEventScope { while (true) awaitPointerEvent() } }
            // The large panel leaves no canvas to keep in view: it counts as the compact one.
            .onGloballyPositioned { if (isOpen && !dragging) onTop(it.localToScreen(Offset(0f, it.size.height - OfficeShellRules.panelHeight(false, compactPx, roomPx))).y) }
            .testTag("office.panel"),
    ) {
        val toggle = { large = !large }
        val name = stringResource(R.string.images_shortcuts_tools)
        val state = stringResource(if (large) R.string.editor_chat_full else R.string.editor_chat_half)
        Column(
            Modifier.fillMaxWidth().pointerInput(Unit) {
                // Up (negative) grows the sheet.
                detectSettleDrags(Orientation.Vertical, onCancel = { letGo(0f) }, onRelease = { letGo(-it) }) { pull(-it) }
            },
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            // A whole touch target at the panel's top edge; the tabs are over its lower part and keep their own touches.
            Box(
                Modifier.layout { measurable, constraints ->
                    val target = measurable.measure(constraints.copy(minWidth = 0, minHeight = 0))
                    layout(target.width, GrabberRoom.roundToPx()) { target.place(0, 0) }
                }.size(SenkoControl.hitArea)
                    .semantics { contentDescription = name; stateDescription = state }.senkoDisclosure(large, toggle)
                    .clickable(interactionSource = null, indication = null, onClick = toggle).testTag("office.panel.grabber"),
                contentAlignment = Alignment.TopCenter,
            ) {
                Box(Modifier.padding(top = SenkoSpace.s8).size(GrabberWidth, GrabberHeight).clip(CircleShape).background(colors.outline))
            }
        }
        OfficeToolPanel(groups, open, onOpen, Modifier.weight(1f).fillMaxWidth().padding(bottom = foot), body)
    }
}

/** The panel beside the canvas, 320 wide, where the window is at least 700 wide and has no ribbon. */
@Composable
internal fun OfficeSideTools(groups: List<OfficeToolGroup>, open: String, onOpen: (String?) -> Unit, body: @Composable (String) -> Unit) {
    val colors = MaterialTheme.colorScheme
    BackHandler { onOpen(null) }
    Row(Modifier.fillMaxHeight().width(OfficeShellMetrics.sidePanel + SenkoBorder.regular).testTag("office.panel")) {
        Box(Modifier.width(SenkoBorder.regular).fillMaxHeight().background(colors.outlineVariant))
        OfficeToolPanel(groups, open, onOpen, Modifier.fillMaxHeight().weight(1f).background(colors.background).padding(top = SenkoSpace.s8), body)
    }
}

private val GrabberWidth = 32.dp
private val GrabberHeight = 4.dp
/** What the grabber takes of the panel: itself and `space.8` over and under it. */
private val GrabberRoom = 20.dp
/** A tab's side padding and a little air. */
private val TabSides = 12.dp
