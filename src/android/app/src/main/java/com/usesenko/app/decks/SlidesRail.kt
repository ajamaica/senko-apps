package com.usesenko.app.decks

import com.usesenko.app.office.editor.MENU_MIN_WIDTH
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuPlacement
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AddBox
import androidx.compose.material.icons.outlined.ArrowDownward
import androidx.compose.material.icons.outlined.ArrowUpward
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.zIndex
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import kotlin.math.abs
import kotlin.math.roundToInt
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.isSecondaryPressed
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.office.editor.hand
import org.json.JSONArray
import org.json.JSONObject
import com.usesenko.app.ui.direction.inReadingDirection
import com.usesenko.app.ui.theme.rememberSenkoHaptics
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTone

/**
 * The slide thumbnails (spec §3.3): a rail on the leading edge when wide, a strip under the canvas on a phone.
 * Hidden slides are dimmed with an eye-slash; the current one has an ember ring. Long press / right-click opens
 * New, Duplicate, Hide or Show, Move Up/Down and Delete. iOS twin: SlidesRail.swift.
 */
@Composable
fun SlidesRail(model: DeckModel, vertical: Boolean, modifier: Modifier = Modifier) {
    val document = model.state.optJSONObject("document") ?: JSONObject()
    val slides = document.optJSONArray("slides") ?: JSONArray()
    val current = document.optJSONObject("selection")?.optInt("slide") ?: 0
    val list = rememberLazyListState()
    var scrolled by remember { mutableStateOf(false) }
    // The first scroll to the current slide is instant; later changes animate.
    LaunchedEffect(current, slides.length()) {
        if (current >= slides.length()) return@LaunchedEffect
        if (scrolled) list.animateScrollToItem(current) else { list.scrollToItem(current); scrolled = true }
    }
    val surface = MaterialTheme.colorScheme.surfaceContainerLow
    val line = MaterialTheme.colorScheme.outlineVariant
    // Larger text gets a taller strip so the slide number stays legible (up to 1.3x).
    val stripHeight = (SlidesLayout.STRIP_HEIGHT * LocalDensity.current.fontScale.coerceIn(1f, 1.3f)).dp
    // The cream strip/rail is separated from the grey canvas by a hairline, not by a colour shift.
    // The rail's inner (end) edge: on the left when the rail is on the right in RTL.
    val railEdge = Modifier.drawBehind { inReadingDirection { drawLine(line, Offset(size.width, 0f), Offset(size.width, size.height), 1.dp.toPx()) } }
    val stripEdge = Modifier.drawBehind { drawLine(line, Offset(0f, 0f), Offset(size.width, 0f), 1.dp.toPx()) }
    val tile: @Composable (Int) -> Unit = { index -> SlideTile(model, index, slides.length(), slides.optJSONObject(index) ?: JSONObject(), index == current, vertical, stripHeight.value) }
    if (vertical) LazyColumn(modifier.width(SlidesLayout.RAIL_WIDTH.dp).fillMaxHeight().background(surface).then(railEdge).testTag("slides.rail"), list,
        contentPadding = PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) { items(slides.length(), key = { slideKey(slides, it) }) { tile(it) } }
    else LazyRow(modifier.height(stripHeight).fillMaxWidth().background(surface).then(stripEdge).testTag("slides.rail"), list,
        contentPadding = PaddingValues(8.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) { items(slides.length(), key = { slideKey(slides, it) }) { tile(it) } }
}

@Composable
private fun SlideTile(model: DeckModel, index: Int, count: Int, slide: JSONObject, current: Boolean, vertical: Boolean, stripHeight: Float) {
    var menu by remember { mutableStateOf(false) }
    // Long-press then drag reorders (spec §3.3); a long press that does not move opens the menu. Move Up/Down stay as the accessible path.
    var dragging by remember { mutableStateOf(false) }
    var dragOffset by remember { mutableStateOf(0f) }
    var extent by remember { mutableStateOf(1) }
    val haptics = rememberSenkoHaptics()
    val density = LocalDensity.current
    val gap = with(density) { (if (vertical) 12.dp else 10.dp).toPx() }
    val slop = with(density) { 10.dp.toPx() }
    val currentIndex by rememberUpdatedState(index)
    val currentCount by rememberUpdatedState(count)
    fun finishDrag() {
        val moved = dragOffset
        dragging = false; dragOffset = 0f
        if (abs(moved) < slop) { menu = true; return }
        val target = (currentIndex + (moved / (extent + gap)).roundToInt()).coerceIn(0, currentCount - 1)
        if (target != currentIndex && !model.busy) model.slideCommand(currentIndex, "slide.move", JSONObject().put("to", target))
    }
    val moveUp = stringResource(R.string.deck_move_up)
    val moveDown = stringResource(R.string.deck_move_down)
    val hidden = slide.optBoolean("hidden")
    val title = slide.optString("title")
    val ember = MaterialTheme.colorScheme.primary
    val description = buildList {
        add(stringResource(R.string.deck_slide_of, index + 1, count))
        if (title.isNotBlank()) add(title)
        if (hidden) add(stringResource(R.string.deck_hidden))
    }.joinToString(", ")
    Box {
        Row(
            Modifier.zIndex(if (dragging) 1f else 0f)
                .graphicsLayer { if (dragging) { if (vertical) translationY = dragOffset else translationX = dragOffset } }
                .onSizeChanged { extent = if (vertical) it.height else it.width }
                // The drag gesture sits inside (after) the click, so it sees the press first and its long press wins over a tap.
                .clickable(enabled = !model.busy) { model.command("slide.go", JSONObject().put("index", index)) }
                .pointerInput(Unit) { awaitPointerEventScope { while (true) { val e = awaitPointerEvent(); if (e.type == PointerEventType.Press && e.buttons.isSecondaryPressed) menu = true } } }
                .pointerInput(model.busy) {
                    if (!model.busy) detectDragGesturesAfterLongPress(
                        onDragStart = { haptics.longPress(); dragging = true; dragOffset = 0f },
                        onDrag = { change, amount -> change.consume(); dragOffset += if (vertical) amount.y else amount.x },
                        onDragEnd = { finishDrag() },
                        onDragCancel = { dragging = false; dragOffset = 0f },
                    )
                }
                .hand().semantics {
                    contentDescription = description; selected = current
                    customActions = buildList {
                        if (index > 0) add(CustomAccessibilityAction(moveUp) { model.slideCommand(index, "slide.move", JSONObject().put("to", index - 1)); true })
                        if (index < count - 1) add(CustomAccessibilityAction(moveDown) { model.slideCommand(index, "slide.move", JSONObject().put("to", index + 1)); true })
                    }
                }.testTag("slides.rail.slide.${index + 1}"),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            if (vertical) Text("${index + 1}", Modifier.width(24.dp), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Box(
                Modifier.then(if (vertical) Modifier.width((SlidesLayout.RAIL_WIDTH - 54).dp) else Modifier.height((stripHeight - 16).dp).aspectRatio(16f / 9f))
                    .clip(RoundedCornerShape(SenkoRadius.sm))
                    // A backing under the thumbnail, so a hidden (dimmed) slide reads as dimmed on the light cream too.
                    .background(MaterialTheme.colorScheme.surfaceVariant)
                    .border(if (current) SenkoBorder.strong else SenkoBorder.regular, if (current) ember else MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(SenkoRadius.sm)),
            ) {
                DeckThumbnail(model, index, Modifier.alpha(if (hidden) 0.45f else 1f))
                if (hidden) Icon(Icons.Outlined.VisibilityOff, null,
                    Modifier.align(Alignment.BottomEnd).padding(3.dp).background(MaterialTheme.colorScheme.surface, RoundedCornerShape(SenkoRadius.xs)).padding(2.dp).size(SenkoIconSize.inline),
                    tint = MaterialTheme.colorScheme.onSurface)
                if (!vertical) Text("${index + 1}", Modifier.align(Alignment.TopStart).padding(3.dp).background(MaterialTheme.colorScheme.surface.copy(alpha = 0.9f), RoundedCornerShape(SenkoRadius.xs)).padding(horizontal = 3.dp),
                    style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurface)
            }
        }
        SenkoMenu(menu, { menu = false }, SlidesPopupTags, minWidth = MENU_MIN_WIDTH, placement = SenkoMenuPlacement.InsideMargin) {
            val idle = !model.busy
            // One serialized model call selects this slide, then runs the command: it can never hit another slide.
            fun run(id: String, params: JSONObject = JSONObject()) { if (model.busy) return; menu = false; model.slideCommand(index, id, params) }
            MenuEntry(Icons.Outlined.AddBox, R.string.deck_new_slide_menu, "new", idle) { run("slide.new", JSONObject().put("at", index + 1)) }
            MenuEntry(Icons.Outlined.ContentCopy, R.string.deck_duplicate_slide_menu, "duplicate", idle) { run("slide.duplicate") }
            MenuEntry(if (hidden) Icons.Outlined.Visibility else Icons.Outlined.VisibilityOff, if (hidden) R.string.deck_show_slide_menu else R.string.deck_hide_slide_menu, "hide", idle) { run("slide.hide") }
            if (index > 0) MenuEntry(Icons.Outlined.ArrowUpward, R.string.deck_move_up, "up", idle) { run("slide.move", JSONObject().put("to", index - 1)) }
            if (index < count - 1) MenuEntry(Icons.Outlined.ArrowDownward, R.string.deck_move_down, "down", idle) { run("slide.move", JSONObject().put("to", index + 1)) }
            SenkoMenuDivider()
            MenuEntry(Icons.Outlined.Delete, R.string.deck_delete_slide_menu, "delete", idle && count > 1, danger = true) { run("slide.delete") }
        }
    }
}

/** A rail menu row; a disabled row is dimmed even when it is the red Delete. */
@Composable
private fun MenuEntry(icon: ImageVector, label: Int, tag: String, enabled: Boolean, danger: Boolean = false, onClick: () -> Unit) {
    SenkoMenuItem(stringResource(label), onClick, Modifier.testTag("slides.rail.menu.$tag"), icon = icon, enabled = enabled, tone = if (danger) SenkoMenuTone.Destructive else SenkoMenuTone.Default)
}

/** A stable key per slide, so menu and thumbnail state follows the slide when slides move. */
private fun slideKey(slides: JSONArray, index: Int): Long = slides.optJSONObject(index)?.optLong("id")?.takeIf { it != 0L } ?: -(index + 1L)
