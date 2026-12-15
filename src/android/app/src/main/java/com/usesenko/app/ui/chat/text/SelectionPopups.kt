package com.usesenko.app.ui.chat.text

import androidx.compose.runtime.MutableState
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import com.usesenko.app.ui.chat.SelectionController

/**
 * Where the selection UI's popups go, as pure functions of the anchor, the window and the popup's
 * measured size. Every result is clamped so the popup stays fully inside the window (or viewport).
 */
internal object SelectionPopups {

    private fun IntOffset.clampedInto(window: IntSize, popup: IntSize) = IntOffset(
        x.coerceIn(0, (window.width - popup.width).coerceAtLeast(0)),
        y.coerceIn(0, (window.height - popup.height).coerceAtLeast(0)),
    )

    /**
     * The Compose text toolbar ([com.usesenko.app.ui.chat.SenkoMarkdownTextToolbar]): centred on the
     * selection, 8 px above it, or below when there is no room above.
     */
    fun textToolbar(anchor: IntRect, window: IntSize, popup: IntSize): IntOffset {
        val x = (anchor.left + anchor.width / 2 - popup.width / 2).coerceIn(0, (window.width - popup.width).coerceAtLeast(0))
        val above = anchor.top - popup.height - TEXT_TOOLBAR_GAP
        val y = if (above >= 0) above else (anchor.bottom + TEXT_TOOLBAR_GAP).coerceAtMost((window.height - popup.height).coerceAtLeast(0))
        return IntOffset(x, y)
    }

    private const val TEXT_TOOLBAR_GAP = 8

    /** A menu opened from a toolbar button: centred under [anchor] (the button's bottom centre), above it when it would run off the bottom. */
    fun menuUnder(anchor: Offset, window: IntSize, popup: IntSize): IntOffset {
        val below = (anchor.y + MENU_GAP).toInt()
        val y = if (below + popup.height > window.height) (anchor.y - popup.height - MENU_GAP).toInt() else below
        return IntOffset((anchor.x - popup.width / 2f).toInt(), y).clampedInto(window, popup)
    }

    private const val MENU_GAP = 4

    /** A handle's hit box: horizontally centred on the anchor, its top on the anchor (the dot hangs below the line). */
    fun handleBox(anchor: Offset, window: IntSize, popup: IntSize): IntOffset =
        IntOffset((anchor.x - popup.width / 2).toInt(), anchor.y.toInt()).clampedInto(window, popup)

    /** Margin under the viewport top for the toolbar of a selection that is entirely off screen. */
    private const val OFF_SCREEN_TOP_MARGIN = 12

    /** Gap above a selection: clears the handle dot. A cursor needs only a small gap. */
    private const val SELECTION_GAP = 48
    private const val CURSOR_GAP = 8

    /** The anchor that means "the selection is off screen". */
    val OFF_SCREEN = IntRect(0, 0, 0, 0)

    /**
     * The SenkoTextKit selection toolbar, kept inside [viewport] (the chat list's window bounds, or the
     * window). A selection prefers the space above it (the menu must not cover the text it acts on); a
     * right-click cursor prefers below (desktop convention); each falls back to the other side. The
     * [OFF_SCREEN] anchor pins the bar to the top centre, except for a cursor, where (0,0) is a real point.
     * [preferredCenterX] (the handles' midpoint, or the dragged handle) overrides the anchor's centre.
     */
    fun selectionToolbar(anchor: IntRect, viewport: Rect?, preferredCenterX: Float?, atCursor: Boolean, window: IntSize, popup: IntSize): IntOffset {
        val top = viewport?.top?.toInt() ?: 0
        val bottom = viewport?.bottom?.toInt() ?: window.height
        val left = viewport?.left?.toInt() ?: 0
        val right = viewport?.right?.toInt() ?: window.width
        val maxY = (bottom - popup.height).coerceAtLeast(top)
        val maxX = (right - popup.width).coerceAtLeast(left)
        if (!atCursor && anchor == OFF_SCREEN) {
            return IntOffset(((left + right) / 2 - popup.width / 2).coerceIn(left, maxX), (top + OFF_SCREEN_TOP_MARGIN).coerceIn(top, maxY))
        }
        val gap = if (atCursor) CURSOR_GAP else SELECTION_GAP
        val centerX = preferredCenterX?.toInt() ?: (anchor.left + anchor.width / 2)
        val above = anchor.top - popup.height - gap
        val below = anchor.bottom + gap
        val y = when {
            atCursor -> if (below + popup.height <= bottom) below else above
            above >= top -> above
            else -> below
        }
        return IntOffset((centerX - popup.width / 2).coerceIn(left, maxX), y.coerceIn(top, maxY))
    }

    /**
     * What the selection toolbar anchors to: a right-click point; else the line under the handle being
     * (or last) dragged; else the end line of the selection; else the visible selection's bounds.
     */
    fun toolbarAnchor(
        menuPoint: Offset?,
        handle: SelectionController.Handle?,
        handleLine: (SelectionController.Handle) -> Rect?,
        endLine: () -> Rect?,
        visibleBounds: () -> Rect?,
    ): Rect? {
        if (menuPoint != null) return Rect(menuPoint.x, menuPoint.y, menuPoint.x, menuPoint.y)
        return handle?.let(handleLine) ?: endLine() ?: visibleBounds()
    }

    /** A zero-size selection anchor means the selection is off screen; a right-click point is zero-size by nature. */
    fun hidesToolbar(menuPoint: Offset?, anchor: Rect?): Boolean =
        menuPoint == null && anchor != null && anchor.width <= 0f && anchor.height <= 0f

    fun toIntAnchor(anchor: Rect?): IntRect =
        anchor?.let { IntRect(it.left.toInt(), it.top.toInt(), it.right.toInt(), it.bottom.toInt()) } ?: OFF_SCREEN

    /** Horizontal centre of the toolbar: the cursor, the dragged handle, or the midpoint of the handles. */
    fun toolbarCenterX(menuPoint: Offset?, handle: SelectionController.Handle?, handleX: (SelectionController.Handle) -> Float?, midpoint: () -> Float?): Float? =
        menuPoint?.x ?: handle?.let(handleX) ?: midpoint()

    /** Midpoint between two handles, or the one that is on screen. */
    fun midpoint(start: Offset?, end: Offset?): Float? = when {
        start != null && end != null -> (start.x + end.x) / 2f
        else -> (start ?: end)?.x
    }

    /**
     * Handle anchors to draw. While a drag is active each handle stays where it was when the drag began
     * (its popup must not move under the finger); otherwise both follow the selection. Returns the new
     * frozen pair, which is also what to draw when non-null.
     */
    fun freeze(dragging: Boolean, frozen: Pair<Offset?, Offset?>, live: Pair<Offset?, Offset?>): Pair<Offset?, Offset?> =
        if (dragging) (frozen.first ?: live.first) to (frozen.second ?: live.second) else null to null

    /** Toast preview of copied text: up to 40 characters, else 37 and an ellipsis. */
    fun preview(text: String): String = if (text.length > 40) text.take(37) + "…" else text
}

/**
 * Edge auto-scroll while a selection drag sits near the top or bottom of the list: up to [MAX_PX] per
 * tick, growing linearly across the [ZONE_PX] band. Negative scrolls towards the top. A reversed list
 * (chat: newest at the bottom) takes the opposite sign for the same intent.
 */
internal object EdgeAutoScroll {
    const val ZONE_PX = 80f
    const val MAX_PX = 14f
    const val TICK_MS = 16L

    fun delta(localY: Float, viewportHeight: Int, reverseLayout: Boolean): Float {
        val magnitude = when {
            localY < ZONE_PX -> -((ZONE_PX - localY) / ZONE_PX) * MAX_PX
            localY > viewportHeight - ZONE_PX -> ((localY - (viewportHeight - ZONE_PX)) / ZONE_PX) * MAX_PX
            else -> 0f
        }
        return if (reverseLayout) -magnitude else magnitude
    }
}

/**
 * One handle popup's drag: the anchor when it starts, plus the deltas since. It answers only for the
 * intent it published itself, so an idle popup leaving composition, or a popup whose drag another
 * gesture took over, leaves that gesture's intent alone.
 */
internal class HandleDragPublisher(
    private val intent: MutableState<SelectionController.DragIntent?>,
    private val handle: SelectionController.Handle,
) {
    private var published: SelectionController.DragIntent? = null

    private fun publish(point: Offset) {
        published = SelectionController.DragIntent(point, handle).also { intent.value = it }
    }

    private fun owned(): SelectionController.DragIntent? = published?.takeIf { it === intent.value }

    fun start(anchor: Offset) = publish(anchor)

    fun moveBy(delta: Offset) {
        owned()?.let { publish(it.point + delta) }
    }

    fun release() {
        if (owned() != null) intent.value = null
        published = null
    }
}

/** Decisions of the selection gestures, outside the pointer-input scope that cannot be unit tested. */
internal object SelectionGestures {

    /** While waiting for a long-press: a release is a tap, travel past slop is a scroll. */
    enum class Wait { Continue, Tap, Scroll }

    fun whileWaiting(pressed: Boolean, travelledPx: Float, slopPx: Float): Wait = when {
        !pressed -> Wait.Tap
        travelledPx >= slopPx -> Wait.Scroll
        else -> Wait.Continue
    }

    /** A tap (or plain click) clears a selection only when it lands on selectable text. */
    fun tapClears(hasSelection: Boolean, landsOnShard: Boolean): Boolean = hasSelection && landsOnShard

    /** After a long-press, movement within slop leaves the word selection alone. */
    fun dragBegins(alreadyDragging: Boolean, travelledPx: Float, slopPx: Float): Boolean = alreadyDragging || travelledPx >= slopPx

    /**
     * Whether a mouse press is the second click of a double-click: a previous click exists, within the
     * double-tap timeout, within two slops of it.
     */
    fun isDoubleClick(lastClickMs: Long, downMs: Long, timeoutMs: Long, distancePx: Float, slopPx: Float): Boolean =
        lastClickMs != 0L && downMs - lastClickMs <= timeoutMs && distancePx <= slopPx * 2

    /** One pointer change of a held mouse button; [travelledPx] is measured from the press. */
    class MouseStep(
        val window: Offset,
        val pressed: Boolean,
        val travelledPx: Float,
        val uptimeMs: Long,
        val position: Offset,
        val consume: () -> Unit,
    )

    /**
     * Follows a mouse press until it ends. Past slop, [begin] starts a selection (false when the press
     * was not on text) and from then on each step publishes to [intent], which a gesture that ends any
     * way at all leaves null: a release, a pointer that vanished ([next] gives null), or cancellation
     * while waiting in [next]. Returns the release of a press that never dragged, which is a click, and
     * null otherwise. Inline so that [next] can suspend in a pointer scope.
     */
    inline fun followMousePress(
        slopPx: Float,
        intent: MutableState<SelectionController.DragIntent?>,
        begin: () -> Boolean,
        next: () -> MouseStep?,
    ): MouseStep? {
        var dragging = false
        try {
            while (true) {
                val step = next() ?: return null
                if (!step.pressed) return step.takeUnless { dragging }
                if (!dragging) {
                    if (step.travelledPx < slopPx) continue
                    if (!begin()) return null
                    dragging = true
                }
                intent.value = SelectionController.DragIntent(step.window, SelectionController.Handle.End)
                step.consume()
            }
        } finally {
            if (dragging) intent.value = null
        }
    }
}
