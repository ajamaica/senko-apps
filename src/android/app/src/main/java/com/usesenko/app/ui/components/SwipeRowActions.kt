package com.usesenko.app.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.AnchoredDraggableDefaults
import androidx.compose.foundation.gestures.AnchoredDraggableState
import androidx.compose.foundation.gestures.DraggableAnchors
import androidx.compose.foundation.gestures.FlingBehavior
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.anchoredDraggable
import androidx.compose.foundation.gestures.animateTo
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import kotlin.math.roundToInt
import kotlinx.coroutines.launch
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.rememberSenkoHaptics

/** A trailing action and its caller-owned operation. */
data class SwipeRowAction(
    val label: String,
    val icon: ImageVector,
    val containerColor: Color,
    val contentColor: Color,
    val onClick: () -> Unit,
)

/** Reveals trailing actions while the caller continues to own the row content. */
@Composable
fun SwipeRowActions(
    actions: List<SwipeRowAction>,
    modifier: Modifier = Modifier,
    actionWidth: Dp = 88.dp,
    rowColor: Color = MaterialTheme.colorScheme.surfaceContainerLow,
    content: @Composable () -> Unit,
) {
    if (actions.isEmpty()) {
        Box(modifier) { content() }
        return
    }

    val density = LocalDensity.current
    val haptics = rememberSenkoHaptics()
    // The gesture, its thresholds and the fling are the library's, which keeps the row between its anchors however hard
    // the flick; the spring it settles on is the shared one.
    val motion = remember { AnchoredDraggableState(false) }
    val settle = SenkoMotion.settleSpec<Float>(LocalReduceMotion.current)
    val fling = AnchoredDraggableDefaults.flingBehavior(motion, animationSpec = settle)
    val jobs = rememberCoroutineScope()
    var measuredHeight by remember { mutableIntStateOf(0) }
    val travel = with(density) { actionWidth.toPx() * actions.size }
    SideEffect {
        motion.updateAnchors(DraggableAnchors {
            false at 0f
            true at -travel
        })
    }
    LaunchedEffect(motion.settledValue) {
        if (motion.settledValue) haptics.thresholdCrossed()
    }
    Box(modifier.clipToBounds()) {
        ActionTray(actions, actionWidth, with(density) { measuredHeight.toDp() }) { action ->
            // First, so a delete never waits for the row to close.
            action.onClick()
            jobs.launch { motion.animateTo(false, settle) }
        }
        SlidingRow(motion, fling, rowColor, actions, onHeight = { measuredHeight = it }, content = content)
    }
}

@Composable
private fun BoxScope.ActionTray(
    actions: List<SwipeRowAction>,
    actionWidth: Dp,
    height: Dp,
    onAction: (SwipeRowAction) -> Unit,
) {
    Row(Modifier.align(Alignment.CenterEnd).height(height)) {
        for (action in actions) {
            Column(
                Modifier.width(actionWidth).fillMaxHeight().background(action.containerColor)
                    .clickable(role = Role.Button) { onAction(action) },
                verticalArrangement = Arrangement.Center,
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Icon(action.icon, contentDescription = action.label, tint = action.contentColor)
                Spacer(Modifier.height(4.dp))
                Text(action.label, color = action.contentColor, style = MaterialTheme.typography.labelSmall)
            }
        }
    }
}

@Composable
private fun SlidingRow(
    motion: AnchoredDraggableState<Boolean>,
    fling: FlingBehavior,
    rowColor: Color,
    actions: List<SwipeRowAction>,
    onHeight: (Int) -> Unit,
    content: @Composable () -> Unit,
) {
    Box(
        // The offset mirrors in RTL and this anchoredDraggable overload reverses the drag there, so the row
        // follows the finger either way and uncovers the tray at the trailing edge.
        Modifier.offset {
            IntOffset(if (motion.offset.isNaN()) 0 else motion.offset.roundToInt(), 0)
        }.fillMaxWidth().background(rowColor)
            .onSizeChanged { onHeight(it.height) }
            // The swipe's actions without the swipe, for screen readers and switch access.
            .semantics {
                customActions = actions.map { action -> CustomAccessibilityAction(action.label) { action.onClick(); true } }
            }
            .anchoredDraggable(motion, Orientation.Horizontal, flingBehavior = fling),
    ) { content() }
}
