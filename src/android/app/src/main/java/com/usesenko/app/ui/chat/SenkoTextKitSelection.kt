package com.usesenko.app.ui.chat

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.Stable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.referentialEqualityPolicy
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.IntSize
import com.usesenko.app.ui.chat.text.SelectionGeometry
import com.usesenko.app.ui.chat.text.SelectionRules
import com.usesenko.app.ui.chat.text.ShardLayout
import com.usesenko.app.ui.chat.text.TextLayoutShardLayout

/*
 * SenkoTextKit: text selection for the chat list that survives LazyColumn recycling.
 *
 * Compose's SelectionContainer anchors a selection to registered Selectables, and a LazyColumn item
 * that scrolls away disposes its Selectable, which collapses the selection. Here the selection is
 * stored as stable (message, shard, offset) endpoints in a [SelectionController] that lives above the
 * list. Each text on screen registers a [TextShard]; one that scrolls away unregisters, but the
 * endpoints stay valid, and its highlight returns when it registers again.
 *
 * The decisions are in [SelectionRules] (layout-free) and [SelectionGeometry]; gestures, handles and
 * the toolbar are in SenkoTextKitGesture.kt.
 */

/**
 * Stable identity of one text inside the chat list: [messageId] scopes to a message, [shardId] to a
 * text within it (MdText ids are "<fragment id>#<n>").
 */
data class TextShardId(val messageId: String, val shardId: String)

/**
 * A text on screen, as registered with [SelectionController]: its plain text, its layout, and lambdas
 * that read its current window position and size (re-read on every use, since the list scrolls).
 */
class TextShard internal constructor(
    val id: TextShardId,
    /** The text as shown; what a selection copies. */
    val plainText: String,
    internal val layout: ShardLayout,
    /** Top-left in window coordinates, [Offset.Zero] once detached from layout. */
    val positionInWindow: () -> Offset,
    val sizePx: () -> IntSize,
    /** Optional rendered-offset → markdown-offset mapping, for markdown-preserving copies. */
    val renderedToRawOffset: ((Int) -> Int)? = null,
    /** This shard's markdown source, paired with [renderedToRawOffset]. */
    val rawMarkdown: String? = null,
    /** A long-press selects the whole shard (a table cell) instead of the clause under the finger. */
    val isAtomicUnit: Boolean = false,
) {
    constructor(
        id: TextShardId,
        plainText: String,
        textLayoutResult: TextLayoutResult,
        positionInWindow: () -> Offset,
        sizePx: () -> IntSize,
        renderedToRawOffset: ((Int) -> Int)? = null,
        rawMarkdown: String? = null,
        isAtomicUnit: Boolean = false,
    ) : this(id, plainText, TextLayoutShardLayout(textLayoutResult), positionInWindow, sizePx, renderedToRawOffset, rawMarkdown, isAtomicUnit)

    /** The Compose layout behind this shard, when it was built from one. */
    val textLayoutResult: TextLayoutResult? get() = (layout as? TextLayoutShardLayout)?.result
}

/** One end of a selection; stays valid while its shard is off screen. */
data class TextPosition(
    val shard: TextShardId,
    /** Offset into the shard's [TextShard.plainText]. */
    val charOffset: Int,
)

/** A selection, possibly spanning shards and messages. [start] is where it began, not necessarily first. */
data class TextSelection(val start: TextPosition, val end: TextPosition)

/**
 * The texts on screen, in registration order. A registry entry survives being replaced in place, so
 * the order stays put across recompositions, and the immutable map is swapped whole so that readers
 * in composition and in draw invalidate through snapshot state. Main thread only.
 */
private class ShardRegistry {
    var byId by mutableStateOf<Map<TextShardId, TextShard>>(emptyMap(), referentialEqualityPolicy())
        private set

    fun put(shard: TextShard) {
        byId = byId + (shard.id to shard)
    }

    fun remove(id: TextShardId) {
        if (id in byId) byId = byId - id
    }

    fun removeInstance(shard: TextShard) {
        if (byId[shard.id] === shard) byId = byId - shard.id
    }
}

/**
 * The selection of one text surface (the whole chat list) and the registry of its texts on screen.
 * Hoist it above the list so it outlives every item.
 */
@Stable
class SelectionController {
    /** A selection endpoint in reading order: the start (left/top) or end (right/bottom) handle. */
    enum class Handle { Start, End }

    /** The active selection, or null. */
    val selection: MutableState<TextSelection?> = mutableStateOf(null)

    /**
     * The selection was made with a mouse: no handle dots (a cursor re-adjusts by dragging again, and
     * the dots would cover text and catch clicks). Per selection, so a 2-in-1 gets them back on touch.
     */
    val selectionFromMouse: MutableState<Boolean> = mutableStateOf(false)

    /**
     * Each message's markdown, published by its texts while composed, so the whole-message copies keep
     * working after the selected texts scroll away. Snapshot state: a publish during a frame shows the
     * toolbar's markdown actions on the next one. A clear keeps the messages still on screen.
     */
    private val messageMarkdown = mutableStateMapOf<String, String>()

    fun rememberMessageMarkdown(messageId: String, markdown: String) {
        if (markdown.isEmpty() || messageMarkdown[messageId] == markdown) return
        messageMarkdown[messageId] = markdown
    }

    /** The selected message's markdown; null across messages or when never published. */
    fun selectionMessageMarkdown(): String? = singleMessageId()?.let { messageMarkdown[it] }

    /** Copy Table (the table's markdown) and Copy Table Image, published by a composed table. */
    class TableActions(val copyTableMarkdown: () -> Unit, val copyTableImage: () -> Unit)

    private val tableActions = mutableStateMapOf<String, TableActions>()

    fun rememberTableActions(messageId: String, actions: TableActions) {
        tableActions[messageId] = actions
    }

    fun forgetTableActions(messageId: String) {
        tableActions.remove(messageId)
    }

    /** Table actions of the selected message, so the one selection toolbar can offer them. */
    fun selectionTableActions(): TableActions? = singleMessageId()?.let { tableActions[it] }

    /**
     * Where a drag (long-press extension or handle) is, in window coordinates, and which endpoint it
     * moves; null when no finger is down. SelectionDragTracker turns it into selection updates, also while
     * the list auto-scrolls under a resting finger. Compared by reference, so two gestures publishing the
     * same point stay told apart: each owns only the instance it wrote.
     */
    val dragIntent: MutableState<DragIntent?> = mutableStateOf(null, referentialEqualityPolicy())

    data class DragIntent(val point: Offset, val handle: Handle)

    /** Texts on screen by id; iteration order decides ties in hit-testing. */
    private val registry = ShardRegistry()
    private val shards: Map<TextShardId, TextShard> get() = registry.byId

    fun register(shard: TextShard) = registry.put(shard)

    fun unregister(id: TextShardId) = registry.remove(id)

    /** Removes [shard] only if it is still the registration under its id, not a newer one. */
    fun unregister(shard: TextShard) = registry.removeInstance(shard)

    internal fun currentShards(): Map<TextShardId, TextShard> = shards

    private fun windowY(id: TextShardId): Float? = shards[id]?.positionInWindow()?.y

    private fun TextShard.offsetAt(local: Offset): Int = layout.offsetAt(local).coerceIn(0, plainText.length)

    /**
     * The character nearest a window point: in the shard containing it, else in the vertically nearest
     * shard (so dragging past a text's side still extends). Detached shards are skipped: their zero
     * origin is not a place. Null with no shards.
     */
    fun hitTest(windowPoint: Offset): TextPosition? {
        val candidates = shards.values.filter { it.positionInWindow() != Offset.Zero }
        val (index, local) = SelectionGeometry.nearest(candidates.map { it.positionInWindow() to it.sizePx() }, windowPoint) ?: return null
        val shard = candidates[index]
        return TextPosition(shard.id, shard.offsetAt(local))
    }

    /**
     * The character under a window point, only inside an on-screen shard: no nearest-shard fallback, so a
     * long-press on something unselectable (a user bubble with its own menu) never snaps to assistant
     * text. Detached shards (zero origin) are skipped; the first containing shard in registry order wins.
     * Null when no shard contains the point.
     */
    fun hitTestStrict(windowPoint: Offset): TextPosition? = shards.values.firstNotNullOfOrNull { shard ->
        shard.originIfCovering(windowPoint)?.let { origin -> TextPosition(shard.id, shard.offsetAt(windowPoint - origin)) }
    }

    /**
     * The shard's window origin when it is on screen (a detached shard sits at the zero origin) and
     * covers [windowPoint]; null otherwise. Read once, so the bounds check and the offset agree.
     */
    private fun TextShard.originIfCovering(windowPoint: Offset): Offset? =
        positionInWindow().takeIf { origin -> origin != Offset.Zero && SelectionGeometry.bounds(origin, sizePx()).contains(windowPoint) }

    /** A collapsed selection at [pos]. */
    fun beginSelection(pos: TextPosition) {
        selection.value = TextSelection(pos, pos)
    }

    /**
     * The long-press selection at [pos]: the whole cell for an atomic shard, else the clause around the
     * press ([SelectionRules.clauseAt]), so there is something visible to drag. Collapsed when the shard
     * is not registered, is empty, or (a cell) blank.
     */
    fun beginSelectionWord(pos: TextPosition) {
        val shard = shards[pos.shard]
        val text = shard?.plainText.orEmpty()
        val range = when {
            text.isEmpty() -> null
            shard!!.isAtomicUnit -> SelectionRules.wholeCell(text)
            else -> SelectionRules.clauseAt(text, pos.charOffset).takeIf { it.second > it.first }
        }
        if (range == null) {
            beginSelection(pos)
            return
        }
        selection.value = TextSelection(TextPosition(pos.shard, range.first), TextPosition(pos.shard, range.second))
    }

    fun replaceStart(pos: TextPosition) {
        val current = selection.value ?: return
        if (current.start != pos) selection.value = current.copy(start = pos)
    }

    fun replaceEnd(pos: TextPosition) {
        val current = selection.value ?: return
        if (current.end != pos) selection.value = current.copy(end = pos)
    }

    /**
     * Ends the selection and retires its menu. Rows publish their markdown only when they recompose, so
     * the messages still on screen keep theirs for the next selection; a message that scrolled away
     * publishes again when it comes back.
     */
    fun clearSelection() {
        selection.value = null
        val onScreen = shards.keys.mapTo(HashSet()) { it.messageId }
        messageMarkdown.keys.retainAll(onScreen)
        contextMenuRequest.value = null
    }

    /**
     * Where a right-click asked for the action menu, or null. A mouse menu opens at the cursor rather
     * than following the handles. Cleared with the selection and when an action runs.
     */
    val contextMenuRequest: MutableState<Offset?> = mutableStateOf(null)

    fun requestContextMenu(point: Offset) {
        contextMenuRequest.value = point
    }

    fun dismissContextMenu() {
        contextMenuRequest.value = null
    }

    /**
     * Whether [pos] is inside the selection, by the same reading order as everything else; false when
     * the order cannot be established (an endpoint scrolled away), so a right-click re-selects instead.
     */
    fun selectionContains(pos: TextPosition): Boolean {
        val (first, last) = selection.value?.let(::orderedEndpoints) ?: return false
        return SelectionRules.contains(first, last, pos) { isShardBetween(first.shard, last.shard, it) }
    }

    /** The message both endpoints are in, or null across messages / without a selection. */
    fun singleMessageId(): String? {
        val sel = selection.value ?: return null
        return sel.start.shard.messageId.takeIf { it == sel.end.shard.messageId }
    }

    private fun endpoint(handle: Handle): Pair<TextShard, TextPosition>? {
        val (first, last) = selection.value?.let(::orderedEndpoints) ?: return null
        val pos = if (handle == Handle.Start) first else last
        return shards[pos.shard]?.let { it to pos }
    }

    /**
     * Window point of a handle's knob: the bottom of the endpoint's line, at the left of the first
     * selected character (start) or the right of the last (end). Null while that shard is off screen.
     */
    fun handleAnchor(handle: Handle): Offset? {
        val (shard, pos) = endpoint(handle) ?: return null
        return SelectionGeometry.handlePoint(shard.layout, shard.positionInWindow(), pos.charOffset, handle == Handle.Start)
    }

    /** Whether [p] grabs a handle: the nearer one within 1.5 slops of its knob, which hangs below the line. */
    fun grabHandleAt(p: Offset, hitSlopPx: Float): Handle? {
        val start = SelectionGeometry.grabDistance(handleAnchor(Handle.Start), p, hitSlopPx)
        val end = SelectionGeometry.grabDistance(handleAnchor(Handle.End), p, hitSlopPx)
        return SelectionGeometry.grabbedStart(start, end, hitSlopPx)?.let { if (it) Handle.Start else Handle.End }
    }

    /** Horizontal midpoint between the handles (or the one on screen), for centring the toolbar. */
    fun handlesCenterX(): Float? =
        com.usesenko.app.ui.chat.text.SelectionPopups.midpoint(handleAnchor(Handle.Start), handleAnchor(Handle.End))

    /** Window rect of the character under a handle, so the toolbar can follow the handle being dragged. */
    fun draggedHandleLineRect(handle: Handle): Rect? {
        val (shard, pos) = endpoint(handle) ?: return null
        return SelectionGeometry.handleBox(shard.layout, shard.positionInWindow(), pos.charOffset, handle == Handle.Start)
    }

    /** The selected shards on screen, with whether each holds the first / last endpoint. */
    private fun selectedOnScreen(first: TextPosition, last: TextPosition): List<Triple<TextShard, Boolean, Boolean>> =
        shards.entries.mapNotNull { (id, shard) ->
            val isFirst = id == first.shard
            val isLast = id == last.shard
            if (isFirst || isLast || isShardBetween(first.shard, last.shard, id)) Triple(shard, isFirst, isLast) else null
        }

    /**
     * Window rect of the selection's last visible line: the end character's box when the end shard is on
     * screen, else the last line of the lowest selected shard on screen. The toolbar sits above it.
     */
    fun visibleSelectionEndLineRect(): Rect? {
        val (first, last) = selection.value?.let(::orderedEndpoints) ?: return null
        shards[last.shard]?.let { shard ->
            SelectionGeometry.handleBox(shard.layout, shard.positionInWindow(), last.charOffset, start = false)?.let { return it }
        }
        var lowest: TextShard? = null
        var lowestBottom = Float.NEGATIVE_INFINITY
        for ((shard, _, _) in selectedOnScreen(first, last)) {
            val origin = shard.positionInWindow()
            if (origin == Offset.Zero) continue
            val bottom = origin.y + shard.sizePx().height
            if (bottom > lowestBottom) {
                lowestBottom = bottom
                lowest = shard
            }
        }
        val tail = lowest ?: return null
        return SelectionGeometry.lastLineRect(tail.layout, tail.positionInWindow(), tail.sizePx())
    }

    /** Window bounds of the visible part of the selection; null when none of it is on screen. */
    fun visibleSelectionWindowRect(): Rect? {
        val (first, last) = selection.value?.let(::orderedEndpoints) ?: return null
        val parts = selectedOnScreen(first, last).mapNotNull { (shard, isFirst, isLast) ->
            val len = shard.layout.textLength
            if (len <= 0) return@mapNotNull null
            val from = if (isFirst) first.charOffset.coerceIn(0, len) else 0
            val to = if (isLast) last.charOffset.coerceIn(0, len) else len
            SelectionGeometry.selectedBounds(shard.layout, shard.positionInWindow(), from, to)
        }
        return SelectionGeometry.union(parts)
    }

    /** Endpoints in reading order ([SelectionRules.ordered]); null when that needs an off-screen shard. */
    fun orderedEndpoints(sel: TextSelection): Pair<TextPosition, TextPosition>? =
        SelectionRules.ordered(sel.start, sel.end, ::windowY)

    /**
     * The selected text. Within one shard, the exact substring. Across shards, the on-screen shards from
     * one endpoint to the other ([SelectionRules.walk]), or, inside one message whose markdown is known,
     * the markdown between the ends when the selection crosses a code block, table or display math
     * ([SelectionRules.spliceAcrossBlocks]). Never the whole message for a partial selection.
     * [documentRegistry] supplies texts of shards that are not registered.
     */
    fun selectedPlainText(documentRegistry: Map<TextShardId, String> = emptyMap()): String {
        val sel = selection.value ?: return ""
        fun textOf(id: TextShardId) = shards[id]?.plainText ?: documentRegistry[id]
        val ordered = orderedEndpoints(sel)
        if (ordered == null) {
            // An endpoint scrolled away without an order key: what is on screen, else the start shard alone.
            return across(sel.start, sel.end, ::textOf).ifEmpty {
                shards[sel.start.shard]?.plainText?.let { SelectionRules.slice(it, sel.start.charOffset, sel.end.charOffset) }.orEmpty()
            }
        }
        val (first, last) = ordered
        if (first.shard == last.shard) {
            return textOf(first.shard)?.let { SelectionRules.slice(it, first.charOffset, last.charOffset) }.orEmpty()
        }
        return across(first, last, ::textOf)
    }

    private fun across(first: TextPosition, last: TextPosition, textOf: (TextShardId) -> String?): String {
        val onScreen = shards.values.sortedBy { it.positionInWindow().y }.mapNotNull { s -> textOf(s.id)?.let { s.id to it } }
        val walked = SelectionRules.walk(first, last, onScreen)
        if (first.shard.messageId != last.shard.messageId) return walked
        return SelectionRules.spliceAcrossBlocks(messageMarkdown[first.shard.messageId], textOf(first.shard), textOf(last.shard), first, last)
            ?: walked
    }
}

/** The active [SelectionController]; null outside the chat, where texts join no selection. */
val LocalSenkoSelectionController = compositionLocalOf<SelectionController?> { null }

/**
 * Keeps [shard] registered with the current [SelectionController] while this composable is in the
 * composition; nothing without a controller or a shard. Callers pass the current shard on every
 * recomposition. On dispose only this same instance is removed, so a newer registration under the same
 * id survives.
 */
@Composable
fun RegisterSelectionShard(shard: TextShard?) {
    val controller = LocalSenkoSelectionController.current ?: return
    if (shard == null) return
    DisposableEffect(controller, shard) {
        controller.register(shard)
        onDispose { controller.unregister(shard) }
    }
}

/** The endpoints of [selection] in stored order, for a draw that has no reading order to go by. */
private fun storedOrder(selection: TextSelection): Pair<TextPosition, TextPosition> {
    val (start, end) = selection
    return if (start.shard == end.shard && start.charOffset <= end.charOffset) start to end else end to start
}

/**
 * Paints the part of [selection] inside one shard, in that shard's coordinates; call from a drawBehind
 * on the text that registered it. A shard between the endpoints is filled whole. Without a controller
 * only endpoint shards can be ordered, so only they paint.
 */
fun DrawScope.drawSelectionForShard(
    shardId: TextShardId,
    result: TextLayoutResult,
    selection: TextSelection,
    controller: SelectionController?,
    color: Color,
) {
    val layout = TextLayoutShardLayout(result)
    val len = layout.textLength
    if (len == 0 || layout.lineCount == 0) return
    val (first, last) = controller?.orderedEndpoints(selection) ?: storedOrder(selection)
    val isFirst = first.shard == shardId
    val isLast = last.shard == shardId
    if (!isFirst && !isLast && (controller == null || !controller.isShardBetween(first.shard, last.shard, shardId))) return
    val from = if (isFirst) first.charOffset else 0
    val to = if (isLast) last.charOffset else len
    for (rect in SelectionGeometry.highlightRects(layout, from, to, endsHere = isLast)) {
        drawRect(color = color, topLeft = rect.topLeft, size = rect.size)
    }
}

/** Whether shard [middle] lies between [a] and [b] in reading order ([SelectionRules.isBetween]). */
internal fun SelectionController.isShardBetween(a: TextShardId, b: TextShardId, middle: TextShardId): Boolean =
    SelectionRules.isBetween(a, b, middle) { currentShards()[it]?.positionInWindow()?.y }

/** A [TextShard] whose position and size are read from [coordinatesProvider] (Zero while detached). */
fun buildTextShard(
    id: TextShardId,
    plainText: String,
    layoutResult: TextLayoutResult,
    coordinatesProvider: () -> LayoutCoordinates?,
    rawMarkdown: String? = null,
    renderedToRawOffset: ((Int) -> Int)? = null,
    isAtomicUnit: Boolean = false,
): TextShard = TextShard(
    id = id,
    plainText = plainText,
    textLayoutResult = layoutResult,
    positionInWindow = { coordinatesProvider()?.takeIf { it.isAttached }?.positionInWindow() ?: Offset.Zero },
    sizePx = { coordinatesProvider()?.takeIf { it.isAttached }?.let { IntSize(it.size.width, it.size.height) } ?: IntSize.Zero },
    renderedToRawOffset = renderedToRawOffset,
    rawMarkdown = rawMarkdown,
    isAtomicUnit = isAtomicUnit,
)
