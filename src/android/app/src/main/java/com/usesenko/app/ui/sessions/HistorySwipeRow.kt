package com.usesenko.app.ui.sessions

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalContext
import com.usesenko.app.R
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import kotlin.math.roundToInt
import androidx.compose.ui.platform.LocalLayoutDirection
import com.usesenko.app.ui.direction.readingDelta
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.rememberSenkoHaptics
import com.usesenko.app.ui.theme.senkoSpec

/** A release faster than this is a flick: its direction decides, as on the other swipe rows. */
private val HISTORY_FLICK_VELOCITY = 125.dp

/**
 * Where a released row rests, in reading-relative pixels: the pin action open (one width), More and Delete
 * open (minus two widths), or closed. A flick opens the side being uncovered or closes the row; a slow
 * release goes by which side of half an action the row is on.
 */
internal fun historyRestingOffset(offset: Float, velocity: Float, actionWidth: Float, flickVelocity: Float): Float = when {
    velocity > flickVelocity -> if (offset > 0f) actionWidth else 0f
    velocity < -flickVelocity -> if (offset < 0f) -actionWidth * 2 else 0f
    offset > actionWidth / 2 -> actionWidth
    offset < -actionWidth / 2 -> -actionWidth * 2
    else -> 0f
}

/** Reveals actions without executing a destructive action on a full swipe. */
@Composable
internal fun HistorySwipeRow(
    enabled: Boolean,
    pinned: Boolean,
    onPin: () -> Unit,
    onMore: () -> Unit,
    onDelete: () -> Unit,
    onSelect: () -> Unit,
    content: @Composable () -> Unit,
) {
    val context = LocalContext.current
    val actionWidth = with(LocalDensity.current) { 76.dp.toPx() }
    val flickVelocity = with(LocalDensity.current) { HISTORY_FLICK_VELOCITY.toPx() }
    val haptics = rememberSenkoHaptics()
    val tracker = remember { VelocityTracker() }
    val direction = LocalLayoutDirection.current
    var offset by remember { mutableFloatStateOf(0f) }
    var dragging by remember { mutableStateOf(false) }
    val animatedOffset by animateFloatAsState(offset, senkoSpec(SenkoMotion.STANDARD), label = "History actions")
    LaunchedEffect(enabled, pinned) { offset = 0f }
    fun closeThen(action: () -> Unit) { offset = 0f; action() }
    Box(Modifier.fillMaxWidth().clipToBounds()) {
        if (enabled && (offset != 0f || animatedOffset != 0f)) {
            Row(Modifier.matchParentSize().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                if (offset > 0f || (offset == 0f && animatedOffset > 0f)) {
                    SwipeAction(Icons.Outlined.PushPin, if (pinned) context.getString(R.string.sessionlist_unpin) else context.getString(R.string.sessionlist_pin)) { closeThen(onPin) }
                } else {
                    Spacer(Modifier.weight(1f))
                    SwipeAction(Icons.Outlined.MoreHoriz, context.getString(R.string.filebrowser_more_action)) { closeThen(onMore) }
                    SwipeAction(Icons.Outlined.Delete, context.getString(R.string.scheduled_task_menu_delete), destructive = true) { closeThen(onDelete) }
                }
            }
        }
        Box(Modifier
            .offset { IntOffset((if (dragging) offset else animatedOffset).roundToInt(), 0) }
            .background(MaterialTheme.colorScheme.background)
            .semantics {
                if (enabled) customActions = listOf(
                    CustomAccessibilityAction(if (pinned) context.getString(R.string.sessionlist_unpin) else context.getString(R.string.sessionlist_pin)) { onPin(); true },
                    CustomAccessibilityAction(context.getString(R.string.history_conversation_actions)) { onMore(); true },
                    CustomAccessibilityAction(context.getString(R.string.history_select_conversation)) { onSelect(); true },
                    CustomAccessibilityAction(context.getString(R.string.history_delete_conversation)) { onDelete(); true },
                )
            }
            // offset is reading-relative (Modifier.offset mirrors, pin sits at the start); drag amounts are physical.
            .pointerInput(enabled, actionWidth, direction) {
                if (enabled) detectHorizontalDragGestures(
                    onDragStart = { dragging = true; tracker.resetTracking() },
                    onDragCancel = { dragging = false; offset = 0f },
                    onDragEnd = {
                        dragging = false
                        offset = historyRestingOffset(offset, tracker.calculateVelocity().x, actionWidth, flickVelocity)
                    },
                    onHorizontalDrag = { change, amount ->
                        change.consume()
                        val armed = historyRestingOffset(offset, 0f, actionWidth, flickVelocity)
                        offset = (offset + readingDelta(amount, direction)).coerceIn(-actionWidth * 2, actionWidth)
                        // The row's own travel, already reading-relative; the pointer's position moves with the row.
                        tracker.addPosition(change.uptimeMillis, Offset(offset, 0f))
                        val arming = historyRestingOffset(offset, 0f, actionWidth, flickVelocity)
                        if (arming != armed && arming != 0f) haptics.thresholdCrossed()
                    },
                )
            }) { content() }
    }
}

/**
 * One revealed action tile: icon over label, 76 dp wide, the row's height. No Style component draws a swipe action
 * yet, so the tile is built from tokens here, a plain clickable with the button role like the text button it replaces.
 */
@Composable
private fun SwipeAction(icon: ImageVector, label: String, destructive: Boolean = false, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(SenkoRadius.md)
    val content = if (destructive) colors.onError else colors.onSurface
    Column(
        Modifier.width(76.dp).fillMaxHeight().padding(horizontal = SenkoSpace.s2).clip(shape)
            .background(if (destructive) colors.error else colors.surfaceContainer, shape)
            .then(if (destructive) Modifier else Modifier.border(SenkoBorder.hairline, colors.outlineVariant, shape))
            .clickable(role = Role.Button, onClick = onClick).padding(horizontal = SenkoSpace.s6),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4, Alignment.CenterVertically),
    ) {
        Icon(icon, null, tint = content)
        Text(label, style = MaterialTheme.typography.labelLarge, color = content)
    }
}
