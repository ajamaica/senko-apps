package com.usesenko.app.ui.chat

import android.util.Log
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Notes
import androidx.compose.material.icons.automirrored.outlined.VolumeUp
import androidx.compose.material.icons.outlined.AddComment
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Flag
import androidx.compose.material.icons.outlined.CopyAll
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.TableChart
import androidx.compose.material.icons.outlined.TextFormat
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.AwaitPointerEventScope
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerId
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.PointerType
import androidx.compose.ui.input.pointer.isSecondaryPressed
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.layout.positionOnScreen
import androidx.compose.ui.platform.ClipboardManager
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.window.PopupProperties
import com.usesenko.app.R
import com.usesenko.app.ui.chat.text.EdgeAutoScroll
import com.usesenko.app.ui.chat.text.HandleDragPublisher
import com.usesenko.app.ui.chat.text.SelectionClipboard
import com.usesenko.app.ui.chat.text.SelectionGestures
import com.usesenko.app.ui.chat.text.SelectionMenus
import com.usesenko.app.ui.chat.text.SelectionMenus.Action
import com.usesenko.app.ui.chat.text.SelectionPopups
import kotlinx.coroutines.delay
import com.usesenko.app.ui.theme.rememberSenkoHaptics
import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoElevation
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * SenkoTextKit's selection gesture, mounted on the chat list so it sees pointer events before the
 * list scrolls (Initial pass; the first down is not consumed, so scrolling keeps working).
 *
 * Touch: a long-press on selectable text selects the clause under the finger (strict hit-test, so a
 * press on a user bubble or padding does nothing here), with a haptic tick; dragging on then moves the
 * end endpoint (see [SelectionDragTracker]). A tap on selectable text clears the selection. Movement
 * before the long-press timeout is a scroll and is left alone. A stylus counts as touch.
 *
 * Mouse ([PointerType.Mouse]): a press-drag selects characters at once (there is a wheel to scroll
 * with, so no long-press wait and no word snapping); a double-click selects the clause; a right-click
 * opens the action menu at the cursor, keeping a selection it lands in. Decided per gesture, so a
 * 2-in-1 works with either input.
 */
fun Modifier.senkoTextKitSelectionGesture(
    controller: SelectionController,
    listState: LazyListState,
    rootCoordinates: () -> LayoutCoordinates?,
    /** True for a `reverseLayout` list (the chat). */
    reverseLayout: Boolean = false,
    onLongPressEngaged: () -> Unit = {},
): Modifier = composed {
    val haptics = rememberSenkoHaptics()
    pointerInput(controller, listState, reverseLayout) {
        val longPressMs = android.view.ViewConfiguration.getLongPressTimeout().toLong()
        val doubleTapMs = android.view.ViewConfiguration.getDoubleTapTimeout().toLong()
        val slop = viewConfiguration.touchSlop
        var lastClick = MouseClick.NONE
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            val downWindow = toWindow(down.position, rootCoordinates)
            if (down.type == PointerType.Mouse) {
                lastClick = mouseGesture(controller, down, downWindow, rootCoordinates, slop, doubleTapMs, lastClick)
                return@awaitEachGesture
            }
            // Handle drags arrive through the handle popups' own input, never here.
            var lastWindow = downWindow
            val waited = withTimeoutOrNull(longPressMs) {
                while (true) {
                    val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id }
                        ?: return@withTimeoutOrNull SelectionGestures.Wait.Scroll
                    lastWindow = toWindow(change.position, rootCoordinates)
                    when (val outcome = SelectionGestures.whileWaiting(change.pressed, (change.position - down.position).getDistance(), slop)) {
                        SelectionGestures.Wait.Continue -> Unit
                        SelectionGestures.Wait.Tap -> {
                            if (SelectionGestures.tapClears(controller.selection.value != null, controller.hitTestStrict(lastWindow) != null)) {
                                controller.clearSelection()
                            }
                            return@withTimeoutOrNull outcome
                        }
                        SelectionGestures.Wait.Scroll -> return@withTimeoutOrNull outcome
                    }
                }
                @Suppress("UNREACHABLE_CODE")
                SelectionGestures.Wait.Continue
            }
            if (waited != null) return@awaitEachGesture

            val hit = controller.hitTestStrict(lastWindow) ?: return@awaitEachGesture
            controller.selectionFromMouse.value = false
            controller.beginSelectionWord(hit)
            // Only once something was selected: no buzz for a long-press on unselectable content.
            haptics.longPress()
            onLongPressEngaged()
            down.consume()
            // Until the finger leaves slop the drag would just re-hit the pressed point and collapse
            // the clause back onto one character, so it starts publishing only then.
            var dragging = false
            try {
                while (true) {
                    val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id }
                        ?: return@awaitEachGesture
                    if (!change.pressed) return@awaitEachGesture
                    dragging = SelectionGestures.dragBegins(dragging, (change.position - down.position).getDistance(), slop)
                    if (dragging) {
                        // Edge auto-scroll is the tracker's frame ticker alone; nudging here as well
                        // made upward drags jitter.
                        controller.dragIntent.value =
                            SelectionController.DragIntent(toWindow(change.position, rootCoordinates), SelectionController.Handle.End)
                    }
                    change.consume()
                }
            } finally {
                controller.dragIntent.value = null
            }
        }
    }
}

/** Time and place of the last plain mouse click, for double-click pairing; [NONE] after anything else. */
private data class MouseClick(val uptimeMs: Long, val position: Offset) {
    companion object {
        val NONE = MouseClick(0L, Offset.Zero)
    }
}

/**
 * The mouse branch of [senkoTextKitSelectionGesture], in this order: secondary button → menu at the
 * cursor (selecting the clause under it first unless the cursor is inside the selection); a
 * double-click → the clause; a press-drag → characters from the press point. A click that does neither
 * clears the selection on release, like a tap. Returns the click to pair the next press with.
 */
private suspend fun AwaitPointerEventScope.mouseGesture(
    controller: SelectionController,
    down: PointerInputChange,
    downWindow: Offset,
    rootCoordinates: () -> LayoutCoordinates?,
    slop: Float,
    doubleTapMs: Long,
    lastClick: MouseClick,
): MouseClick {
    // Any press retires a menu a right-click left open (the popup is non-focusable and sees no
    // outside clicks); the highlight stays for the next right-click.
    controller.dismissContextMenu()

    if (currentEvent.buttons.isSecondaryPressed) {
        val hit = controller.hitTestStrict(downWindow) ?: return MouseClick.NONE
        if (!controller.selectionContains(hit)) selectClause(controller, hit)
        controller.requestContextMenu(downWindow)
        down.consume()
        // The release must not reach the click-clears path and close the menu just opened.
        swallowUntilRelease(down.id)
        return MouseClick.NONE
    }

    val double = SelectionGestures.isDoubleClick(
        lastClick.uptimeMs, down.uptimeMillis, doubleTapMs, (down.position - lastClick.position).getDistance(), slop,
    )
    if (double) {
        controller.hitTestStrict(downWindow)?.let { hit ->
            selectClause(controller, hit)
            down.consume()
            swallowUntilRelease(down.id)
            // Not a click itself, or a third click would pair with it.
            return MouseClick.NONE
        }
    }

    // A press that never moves stays available to links and the list: nothing is consumed or
    // selected until the cursor has travelled past slop.
    val release = SelectionGestures.followMousePress(
        slopPx = slop,
        intent = controller.dragIntent,
        begin = begin@{
            // Anchored where the button went down, not where slop has since moved the cursor.
            val anchor = controller.hitTestStrict(downWindow) ?: return@begin false
            controller.selectionFromMouse.value = true
            controller.beginSelection(anchor)
            down.consume()
            true
        },
        next = next@{
            val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id } ?: return@next null
            SelectionGestures.MouseStep(
                window = toWindow(change.position, rootCoordinates),
                pressed = change.pressed,
                travelledPx = (change.position - down.position).getDistance(),
                uptimeMs = change.uptimeMillis,
                position = change.position,
                consume = change::consume,
            )
        },
    ) ?: return MouseClick.NONE
    if (SelectionGestures.tapClears(controller.selection.value != null, controller.hitTestStrict(release.window) != null)) {
        controller.clearSelection()
    }
    return MouseClick(release.uptimeMs, release.position)
}

private fun selectClause(controller: SelectionController, hit: TextPosition) {
    controller.selectionFromMouse.value = true
    controller.beginSelectionWord(hit)
}

/** Consumes the rest of a gesture up to its release, so the release is not read as a new click. */
private suspend fun AwaitPointerEventScope.swallowUntilRelease(pointer: PointerId) {
    do {
        val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == pointer } ?: return
        change.consume()
    } while (change.pressed)
}

private fun toWindow(local: Offset, rootCoordinates: () -> LayoutCoordinates?): Offset {
    val coordinates = rootCoordinates()?.takeIf { it.isAttached } ?: return local
    return local + coordinates.positionInWindow()
}

/**
 * Turns [SelectionController.dragIntent] into selection updates and drives edge auto-scroll. The update
 * re-hit-tests whenever the drag point changes; the auto-scroll is a fixed ~60 Hz ticker that runs while
 * a drag is active, so a finger resting in the edge band keeps scrolling (and extending), and scroll
 * nudges never stack with pointer events. Mount once next to the list.
 */
@Composable
fun SelectionDragTracker(
    controller: SelectionController,
    listState: LazyListState,
    listRootCoordinates: () -> LayoutCoordinates?,
    reverseLayout: Boolean = false,
) {
    LaunchedEffect(controller, listState, listRootCoordinates) {
        snapshotFlow { controller.dragIntent.value }.collect { intent ->
            val target = intent?.let { controller.hitTest(it.point) } ?: return@collect
            if (intent.handle == SelectionController.Handle.Start) controller.replaceStart(target) else controller.replaceEnd(target)
        }
    }
    LaunchedEffect(controller, listState, listRootCoordinates, reverseLayout) {
        snapshotFlow { controller.dragIntent.value != null }.collect { active ->
            if (!active) return@collect
            while (controller.dragIntent.value != null) {
                val intent = controller.dragIntent.value
                val list = listRootCoordinates()
                if (intent != null && list != null && list.isAttached) {
                    val delta = EdgeAutoScroll.delta(intent.point.y - list.positionInWindow().y, list.size.height, reverseLayout)
                    if (delta != 0f) listState.dispatchRawDelta(delta)
                }
                delay(EdgeAutoScroll.TICK_MS)
            }
        }
    }
}

/** A handle popup's touch area; the visible dot inside is [HANDLE_DOT]. */
private val HANDLE_HIT = 56.dp
private val HANDLE_DOT = 14.dp

/** A state bumped every frame, so a composable that reads it re-reads positions that scroll silently. */
@Composable
private fun frameTicks(key: Any): MutableState<Int> {
    val ticks = remember { mutableStateOf(0) }
    LaunchedEffect(key) {
        while (true) {
            withFrameNanos { }
            ticks.value = ticks.value + 1
        }
    }
    return ticks
}

/**
 * The two selection handle dots (iOS-style), each in its own popup so it can hang below the list item
 * unclipped. Hidden for mouse selections. Each handle shows while its own shard is on screen. During a
 * drag both popups stay where the drag began: a popup moving under the finger would turn its local
 * pointer deltas into the wrong window deltas.
 */
@Suppress("UNUSED_PARAMETER")
@Composable
fun SenkoSelectionHandlesHost(
    controller: SelectionController,
    listState: LazyListState,
    reverseLayout: Boolean = false,
) {
    val selection by controller.selection
    if (selection == null || controller.selectionFromMouse.value) return
    // Shard positions change inside the list's layout pass without invalidating this composable.
    frameTicks(controller).value
    val dragging = controller.dragIntent.value != null
    var frozen by remember { mutableStateOf<Pair<Offset?, Offset?>>(null to null) }
    val live = controller.handleAnchor(SelectionController.Handle.Start) to controller.handleAnchor(SelectionController.Handle.End)
    val next = SelectionPopups.freeze(dragging, frozen, live)
    if (next != frozen) frozen = next
    (next.first ?: live.first)?.let { HandleDot(it, SelectionController.Handle.Start, controller) }
    (next.second ?: live.second)?.let { HandleDot(it, SelectionController.Handle.End, controller) }
}

/**
 * Publishes a handle's drag: the anchor when it starts, plus the deltas accumulated since. A popup is
 * its own window, so these pointer positions are popup-local and only the deltas mean anything.
 */
private fun Modifier.handleDrag(controller: SelectionController, handle: SelectionController.Handle, anchorWindow: State<Offset>): Modifier =
    pointerInput(controller, handle) {
        val drag = HandleDragPublisher(controller.dragIntent, handle)
        try {
            detectDragGestures(
                onDragStart = { drag.start(controller.handleAnchor(handle) ?: anchorWindow.value) },
                onDrag = { change, delta ->
                    change.consume()
                    drag.moveBy(delta)
                },
                onDragEnd = drag::release,
                onDragCancel = drag::release,
            )
        } finally {
            // The popup can leave composition mid-drag, when the selection is cleared under the finger.
            drag.release()
        }
    }

@Composable
private fun HandleDot(anchorWindow: Offset, handle: SelectionController.Handle, controller: SelectionController) {
    val color = MaterialTheme.colorScheme.primary
    val radiusPx = with(LocalDensity.current) { (HANDLE_DOT / 2).toPx() }
    val placement = remember(anchorWindow.x, anchorWindow.y, handle) { HandlePlacement(anchorWindow) }
    val latestAnchor = rememberUpdatedState(anchorWindow)
    Popup(popupPositionProvider = placement, properties = PopupProperties(focusable = false, clippingEnabled = false)) {
        Box(
            modifier = Modifier.size(HANDLE_HIT).handleDrag(controller, handle, latestAnchor),
            contentAlignment = Alignment.TopCenter,
        ) {
            // The dot follows the finger while this handle is dragged (the popup itself is frozen).
            val drag = controller.dragIntent.value?.takeIf { it.handle == handle }
            val shift = drag?.let { it.point - anchorWindow } ?: Offset.Zero
            Canvas(
                modifier = Modifier
                    .size(HANDLE_DOT)
                    // The finger's shift is physical; offset would mirror it in RTL. The parent centres the dot.
                    .absoluteOffset { IntOffset(shift.x.toInt(), shift.y.toInt()) },
            ) {
                drawCircle(color = color, radius = radiusPx)
            }
        }
    }
}

private class HandlePlacement(private val anchor: Offset) : PopupPositionProvider {
    override fun calculatePosition(anchorBounds: IntRect, windowSize: IntSize, layoutDirection: LayoutDirection, popupContentSize: IntSize): IntOffset =
        SelectionPopups.handleBox(anchor, windowSize, popupContentSize)
}

/**
 * Callbacks behind the selection toolbar's buttons; null hides a button. Same action set as
 * [SenkoMarkdownTextToolbar].
 */
data class SelectionToolbarActions(
    /** Markdown of the message owning the selection; null across messages. */
    val resolveSelectionMarkdown: () -> String?,
    /** Appends the selected text to the composer. */
    val onAddToInput: ((String) -> Unit)? = null,
    /** Speaks the selected text (iOS "Read Selection"). */
    val onReadAloud: ((String) -> Unit)? = null,
    /**
     * Speaks the whole owning message from its start (iOS "Read from Start"), given its markdown (the
     * TTS layer strips markup). The caller passes null while the reply streams, as iOS does.
     */
    val onReadFromStart: ((String) -> Unit)? = null,
    /**
     * The Senko reply holding the selection, for Report in the "⋯" menu; null hides it (a user
     * message, a selection across messages).
     */
    val reportTarget: (() -> String?)? = null,
    /** Opens the report sheet for that reply. */
    val onReport: ((String) -> Unit)? = null,
)

/**
 * The SenkoTextKit selection toolbar. It anchors to the visible part of the selection
 * ([SelectionPopups.toolbarAnchor]) and follows the handle being dragged, staying with that handle after
 * the drag until a new selection starts; a right-click pins it to the cursor. Kept inside
 * [contentViewportBounds] (the list's window bounds) so it never covers the top bar or the composer.
 * Three actions inline, the rest behind "⋯" ([SelectionMenus.selectionBar]).
 */
@Composable
fun SenkoSelectionToolbarHost(
    controller: SelectionController,
    actions: SelectionToolbarActions? = null,
    contentViewportBounds: () -> Rect? = { null },
) {
    val selection by controller.selection
    if (selection == null) return
    frameTicks(controller).value
    val lastDragged = remember { mutableStateOf<SelectionController.Handle?>(null) }
    LaunchedEffect(controller) {
        snapshotFlow { controller.dragIntent.value?.handle }.collect { if (it != null) lastDragged.value = it }
    }
    LaunchedEffect(controller) {
        // A fresh long-press (collapsed start) drops the preference for the last dragged handle.
        snapshotFlow { controller.selection.value }.collect { if (it != null && it.start == it.end) lastDragged.value = null }
    }
    val handle = controller.dragIntent.value?.handle ?: lastDragged.value
    val menuPoint = controller.contextMenuRequest.value
    val anchorRect = SelectionPopups.toolbarAnchor(
        menuPoint,
        handle,
        controller::draggedHandleLineRect,
        controller::visibleSelectionEndLineRect,
        controller::visibleSelectionWindowRect,
    )
    if (SelectionPopups.hidesToolbar(menuPoint, anchorRect)) return
    val anchor = remember(anchorRect) { SelectionPopups.toIntAnchor(anchorRect) }
    val viewport = contentViewportBounds()
    val centerX = SelectionPopups.toolbarCenterX(menuPoint, handle, { controller.handleAnchor(it)?.x }, controller::handlesCenterX)
    val placement = remember(anchor, viewport, centerX, menuPoint != null) {
        SelectionToolbarPlacement(anchor, viewport, centerX, atCursor = menuPoint != null)
    }
    Popup(
        popupPositionProvider = placement,
        onDismissRequest = { /* a tap on the text clears the selection through the gesture */ },
        properties = PopupProperties(focusable = false, dismissOnBackPress = true, dismissOnClickOutside = false),
    ) {
        SelectionToolbarBar(controller, actions)
    }
}

/** A failed copy (a selection past the Binder limit) must not take the app down. */
internal fun ClipboardManager.trySetText(text: String, report: (RuntimeException) -> Unit = {}): Boolean = try {
    setText(AnnotatedString(text))
    true
} catch (e: RuntimeException) {
    report(e)
    false
}

@Composable
private fun SelectionToolbarBar(controller: SelectionController, actions: SelectionToolbarActions?) {
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val haptics = rememberSenkoHaptics()
    val notes = LocalSenkoPassingNotes.current
    // Capped to the screen: a table selection's long row otherwise sized the bar past the edge.
    val maxWidth = with(LocalDensity.current) { context.resources.displayMetrics.widthPixels.toFloat().toDp() - 16.dp }
    SelectionBarFrame(Modifier.widthIn(max = maxWidth)) {
        val labels = SelectionBarLabels()
        val tableActions = controller.selectionTableActions()
        fun toast(message: String) { notes.show(message, Icons.Outlined.ContentCopy) }
        /** The owning message's markdown, resolved at click time (the cache may fill late), else the selection. */
        fun source() = actions?.resolveSelectionMarkdown?.invoke() ?: controller.selectedPlainText()
        /** Only a write that landed says copied. */
        fun copyWhole(copied: String, write: () -> Boolean) = SelectionClipboard.confirmWrite(
            write = write,
            report = { Log.w(SELECTION_LOG_TAG, "Selection copy failed", it) },
        ) { toast(copied) }
        fun perform(action: Action) {
            when (action) {
                Action.Copy -> {
                    val text = controller.selectedPlainText()
                    if (text.isNotEmpty() && clipboard.trySetText(text) { Log.w(SELECTION_LOG_TAG, "Selection copy failed", it) }) {
                        haptics.confirm()
                        toast(context.getString(R.string.selection_copied_toast, SelectionPopups.preview(text)))
                    }
                }
                Action.CopyAsMarkdown -> source().takeIf { it.isNotEmpty() }?.let {
                    copyWhole(labels.copiedMarkdown) { MarkdownClipboard.copyMarkdown(context, it) }
                }
                Action.CopyAsRichText -> source().takeIf { it.isNotEmpty() }?.let {
                    copyWhole(labels.copiedRichText) { MarkdownClipboard.copyRichText(context, it) }
                }
                Action.CopyAsPlainText -> source().takeIf { it.isNotEmpty() }?.let {
                    copyWhole(labels.copiedPlainText) { MarkdownClipboard.copyPlain(context, it) }
                }
                Action.ReadSelection -> controller.selectedPlainText().takeIf { it.isNotEmpty() }?.let { actions?.onReadAloud?.invoke(it) }
                // The message's own source, not the selection; the selection when the message is unknown.
                Action.ReadFromStart -> source().takeIf { it.isNotEmpty() }?.let { actions?.onReadFromStart?.invoke(it) }
                Action.AddToInput -> controller.selectedPlainText().takeIf { it.isNotEmpty() }?.let { actions?.onAddToInput?.invoke(it) }
                Action.CopyTable -> tableActions?.copyTableMarkdown?.invoke()
                Action.CopyTableImage -> tableActions?.copyTableImage?.invoke()
                Action.Report -> actions?.reportTarget?.invoke()?.let { actions.onReport?.invoke(it) }
                else -> Unit
            }
            controller.clearSelection()
        }
        val entries = SelectionMenus.selectionBar(
            canReadSelection = actions?.onReadAloud != null,
            canReadFromStart = actions?.onReadFromStart != null,
            canAddToInput = actions?.onAddToInput != null,
            hasTable = tableActions != null,
        )
        val items = entries.map { it.toItem(labels, ::perform) }
        items.take(SelectionMenus.INLINE_COUNT).forEachIndexed { index, item ->
            if (index > 0) BarDivider()
            if (item.children.isEmpty()) BarButton(item.label, item.icon, onClick = item.onClick) else InlineSubmenu(item, items.size)
        }
        val reportable = actions?.onReport != null && actions.reportTarget?.invoke() != null
        val overflow = items.drop(SelectionMenus.INLINE_COUNT) +
            listOfNotNull(SelectionMenus.Entry(Action.Report).takeIf { reportable }?.toItem(labels, ::perform))
        if (overflow.isNotEmpty()) {
            BarDivider()
            OverflowMenu(overflow, items.size)
        }
    }
}

private const val SELECTION_LOG_TAG = "SenkoTextKit"

/**
 * The frame both selection toolbars share. Sideways scrolling is the backstop for very narrow screens;
 * the overflow menu is the real answer.
 */
@Composable
internal fun SelectionBarFrame(modifier: Modifier = Modifier, content: @Composable RowScope.() -> Unit) {
    val barColor = MaterialTheme.colorScheme.surfaceContainerHigh
    Surface(
        modifier = modifier,
        shape = RoundedCornerShape(SenkoRadius.md),
        color = barColor,
        tonalElevation = SenkoElevation.raised,
        shadowElevation = SenkoElevation.popup,
        border = BorderStroke(SenkoBorder.hairline, MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f)),
    ) {
        Row(
            modifier = Modifier
                .clip(RoundedCornerShape(SenkoRadius.md))
                .background(barColor)
                .height(40.dp)
                .horizontalScroll(rememberScrollState()),
            verticalAlignment = Alignment.CenterVertically,
            content = content,
        )
    }
}

/** Resolved labels of the selection bar. */
private class SelectionBarLabels(
    val copy: String,
    val addToInput: String,
    val copyFullText: String,
    val copyAsMarkdown: String,
    val copyAsRichText: String,
    val copyAsPlainText: String,
    val readSelection: String,
    val readFromStart: String,
    val readAloud: String,
    val copyTable: String,
    val copyTableImage: String,
    val copiedMarkdown: String,
    val copiedRichText: String,
    val copiedPlainText: String,
    val report: String,
)

@Composable
private fun SelectionBarLabels() = SelectionBarLabels(
    copy = stringResource(R.string.selection_copy),
    addToInput = stringResource(R.string.selection_add_to_chat_input),
    copyFullText = stringResource(R.string.selection_copy_full_text),
    copyAsMarkdown = stringResource(R.string.selection_copy_as_markdown),
    copyAsRichText = stringResource(R.string.selection_copy_as_rich_text),
    copyAsPlainText = stringResource(R.string.selection_copy_as_plain_text),
    // selection_read_aloud reads "Read Selection"; the group parent keeps the plain "Read Aloud".
    readSelection = stringResource(R.string.selection_read_aloud),
    readFromStart = stringResource(R.string.selection_read_from_start),
    readAloud = stringResource(R.string.read_aloud_group),
    copyTable = stringResource(R.string.markdown_table_copy_table),
    copyTableImage = stringResource(R.string.markdown_table_copy_table_image),
    copiedMarkdown = stringResource(R.string.selection_copied_as_markdown_toast),
    copiedRichText = stringResource(R.string.selection_copied_as_rich_text_toast),
    copiedPlainText = stringResource(R.string.selection_copied_as_plain_text_toast),
    report = stringResource(R.string.report_reply_menu),
)

/** A bar entry with its label and handler; a submenu when [children] is not empty. */
private class BarItem(val label: String, val icon: ImageVector, val children: List<BarItem>, val onClick: () -> Unit)

private fun SelectionMenus.Entry.toItem(labels: SelectionBarLabels, run: (Action) -> Unit): BarItem = BarItem(
    label = when (action) {
        Action.Copy -> labels.copy
        Action.CopyFullText -> labels.copyFullText
        Action.CopyAsMarkdown -> labels.copyAsMarkdown
        Action.CopyAsRichText -> labels.copyAsRichText
        Action.CopyAsPlainText -> labels.copyAsPlainText
        Action.ReadAloudGroup -> labels.readAloud
        Action.ReadSelection -> labels.readSelection
        Action.ReadFromStart -> labels.readFromStart
        Action.AddToInput -> labels.addToInput
        Action.CopyTable -> labels.copyTable
        Action.CopyTableImage -> labels.copyTableImage
        Action.Report -> labels.report
        else -> labels.copy
    },
    icon = selectionIcon(action),
    children = children.map { it.toItem(labels, run) },
    onClick = if (children.isEmpty()) ({ run(action) }) else ({}),
)

/**
 * A submenu on the bar: its children open in a popup anchored to this button. The anchor is tracked in
 * screen coordinates because the bar is itself a popup and a nested menu would resolve its anchor
 * against the real window.
 */
@Composable
private fun InlineSubmenu(item: BarItem, itemCount: Int) {
    var open by remember(itemCount, item.label) { mutableStateOf(false) }
    var anchor by remember { mutableStateOf(Offset.Zero) }
    BarButton(item.label + SelectionMenus.submenuMark(expanded = false), item.icon, Modifier.trackBottomCentreOnScreen { anchor = it }) { open = true }
    if (!open) return
    val placement = remember(anchor) { MenuPlacement(anchor) }
    Popup(popupPositionProvider = placement, onDismissRequest = { open = false }, properties = PopupProperties(focusable = false)) {
        MenuSurface {
            for (child in item.children) {
                MenuRow(child.label, Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
                    open = false
                    child.onClick()
                }
            }
        }
    }
}

/**
 * The "⋯" overflow. A sibling popup driven by the button's screen position (positionOnScreen: inside the
 * bar's popup, window coordinates come back near zero, and the popup's root view is not the activity's).
 * Submenus expand in place, indented, since this is already a popup inside a popup.
 */
@Composable
// style: exception (System alerts, menus and lists: the text selection bar's overflow, standing in for the system text toolbar's; its popup follows the bar on screen)
private fun OverflowMenu(items: List<BarItem>, itemCount: Int) {
    var open by remember(itemCount) { mutableStateOf(false) }
    var anchor by remember { mutableStateOf(Offset.Zero) }
    BarIconButton(Icons.Outlined.MoreHoriz, stringResource(R.string.webpreview_more), Modifier.trackBottomCentreOnScreen { anchor = it }) { open = true }
    if (!open) return
    val placement = remember(anchor) { MenuPlacement(anchor) }
    Popup(
        popupPositionProvider = placement,
        onDismissRequest = { open = false },
        properties = PopupProperties(focusable = true, dismissOnBackPress = true, dismissOnClickOutside = true),
    ) {
        MenuSurface {
            var expanded by remember(open) { mutableStateOf<String?>(null) }
            for (item in items) {
                val isParent = item.children.isNotEmpty()
                val isExpanded = isParent && expanded == item.label
                MenuRow(
                    if (isParent) item.label + SelectionMenus.submenuMark(isExpanded) else item.label,
                    Modifier.padding(horizontal = 16.dp, vertical = 10.dp),
                ) {
                    if (isParent) {
                        expanded = if (isExpanded) null else item.label
                    } else {
                        open = false
                        item.onClick()
                    }
                }
                if (isExpanded) {
                    for (child in item.children) {
                        MenuRow(child.label, Modifier.padding(start = 32.dp, end = 16.dp, top = 10.dp, bottom = 10.dp)) {
                            open = false
                            child.onClick()
                        }
                    }
                }
            }
        }
    }
}

private fun Modifier.trackBottomCentreOnScreen(onAnchor: (Offset) -> Unit): Modifier = onGloballyPositioned { coordinates ->
    val position = coordinates.positionOnScreen()
    onAnchor(Offset(position.x + coordinates.size.width / 2f, position.y + coordinates.size.height))
}

/** SenkoMenu's surface for the bar's own popups (they follow the bar on screen, so they cannot use SenkoMenu's placement). */
@Composable
private fun MenuSurface(content: @Composable () -> Unit) {
    Surface(
        shape = RoundedCornerShape(SenkoRadius.lg),
        color = ChatColors.inputBg,
        shadowElevation = SenkoElevation.menu,
        border = BorderStroke(SenkoBorder.hairline, MaterialTheme.colorScheme.outlineVariant),
    ) {
        Column(Modifier.padding(vertical = 4.dp)) { content() }
    }
}

/** A menu row; [padding] is applied after the click target, so the whole row is clickable. */
@Composable
private fun MenuRow(label: String, padding: Modifier, onClick: () -> Unit) {
    val row = Modifier.clickable(onClick = onClick).then(padding)
    // One line, never wrapped: the menu sizes to its longest label.
    Text(label, row, MaterialTheme.colorScheme.onSurface, softWrap = false, maxLines = 1, style = MaterialTheme.typography.bodyMedium)
}

/** The hairline between two bar entries, inset from the bar's top and bottom. */
@Composable
internal fun BarDivider() {
    val line = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.4f)
    Box(Modifier.fillMaxHeight().padding(vertical = 8.dp).width(0.5.dp).background(line))
}

/** One bar entry: never wraps, because a wrapped label would blow the bar's fixed height. */
@Composable
// style: exception (System alerts, menus and lists: an entry of the text selection bar, which stands in for the system text toolbar)
internal fun BarButton(label: String, icon: ImageVector?, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Row(
        modifier = modifier.clickable(onClick = onClick).padding(horizontal = 8.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            Icon(icon, contentDescription = null, modifier = Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.width(4.dp))
        }
        Text(
            text = label,
            color = MaterialTheme.colorScheme.onSurface,
            style = MaterialTheme.typography.labelLarge,
            softWrap = false,
            maxLines = 1,
        )
    }
}

/** An icon-only bar button, for the overflow. */
@Composable
// style: exception (System alerts, menus and lists: an entry of the text selection bar, which stands in for the system text toolbar)
private fun BarIconButton(icon: ImageVector, description: String, modifier: Modifier = Modifier, onClick: () -> Unit) {
    // The old 20 glyph's frame (size) keeps the entry's touch area; the glyph is the control token inside it.
    Box(modifier.clickable(onClick = onClick).padding(horizontal = 8.dp, vertical = 10.dp).size(20.dp), contentAlignment = Alignment.Center) {
        Icon(icon, contentDescription = description, modifier = Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurface)
    }
}

/** The leading icon for a selection action, shared by both selection toolbars. */
internal fun selectionIcon(action: Action): ImageVector = when (action) {
    Action.Copy -> Icons.Outlined.ContentCopy
    Action.CopyFullText -> Icons.Outlined.CopyAll
    Action.CopyAsMarkdown, Action.CopyFullMarkdown -> Icons.Outlined.Code
    Action.CopyAsRichText, Action.CopyFullRichText -> Icons.Outlined.TextFormat
    Action.CopyAsPlainText, Action.CopyFullPlainText -> Icons.AutoMirrored.Outlined.Notes
    Action.ReadAloudGroup, Action.ReadSelection, Action.ReadFromStart -> Icons.AutoMirrored.Outlined.VolumeUp
    Action.AddToInput -> Icons.Outlined.AddComment
    Action.CopyTable -> Icons.Outlined.TableChart
    Action.CopyTableImage -> Icons.Outlined.Image
    Action.Report -> Icons.Outlined.Flag
}

private class MenuPlacement(private val anchor: Offset) : PopupPositionProvider {
    override fun calculatePosition(anchorBounds: IntRect, windowSize: IntSize, layoutDirection: LayoutDirection, popupContentSize: IntSize): IntOffset =
        SelectionPopups.menuUnder(anchor, windowSize, popupContentSize)
}

private class SelectionToolbarPlacement(
    private val anchor: IntRect,
    private val viewport: Rect?,
    private val preferredCenterX: Float?,
    /** A right-click point: no handle clearance, and (0,0) is a real position, not "off screen". */
    private val atCursor: Boolean,
) : PopupPositionProvider {
    override fun calculatePosition(anchorBounds: IntRect, windowSize: IntSize, layoutDirection: LayoutDirection, popupContentSize: IntSize): IntOffset =
        SelectionPopups.selectionToolbar(anchor, viewport, preferredCenterX, atCursor, windowSize, popupContentSize)
}
