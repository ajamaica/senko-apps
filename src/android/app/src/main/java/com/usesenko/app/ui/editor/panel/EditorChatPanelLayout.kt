package com.usesenko.app.ui.editor.panel

import com.usesenko.app.ui.theme.SenkoSettle
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * The panel's ids after `<idPrefix>.`, in the order of src/shared/editor/chat-panel-ids.json, which pins them for both
 * platforms (iOS twin: EditorChatPanelID).
 */
enum class EditorChatPanelId(val suffix: String) {
    PANEL("panel"),
    GRABBER("grabber"),
    HEADER("header"),
    CONTEXT("context"),
    MODEL("model"),
    EXPAND("expand"),
    COLLAPSE("collapse"),
    CLOSE("close"),
    TRANSCRIPT("transcript"),
    EARLIER("earlier"),
    CHIP("chip"),
    CHIP_REMOVE("chip.remove"),
    UPDATED("updated"),
    UNDO("undo"),
    UNDO_OFF("undoOff"),
    COMPOSER("composer"),
    FIELD("field"),
    SEND("send"),
    STOP("stop"),
    ATTACH("attach"),
    MIC("mic"),
    EDIT_EXIT("editExit"),
    /** "Open AI Settings" after a send found no model set up. */
    SETTINGS("settings"),
    /** Hides the panel and leaves Senko working, in the close button's place (the Browser: `onMinimize`). */
    MINIMIZE("minimize");

    /** `<prefix>.<suffix>`, as the panel tags it. */
    fun tag(prefix: String): String = "$prefix.$suffix"

    companion object {
        /**
         * An empty-state suggestion row ([EditorPanelSuggestion]): `<prefix>.suggestion.<suggestion id>`. Not an entry: the
         * shared id list (src/shared/editor/chat-panel-ids.json) names the panel's fixed parts (iOS twin:
         * EditorChatPanelID.suggestion).
         */
        fun suggestion(prefix: String, suggestionId: String): String = "$prefix.suggestion.$suggestionId"
    }
}

/**
 * What the half or full sheet keeps when its height is short (a small phone at large text sizes with the keyboard up), so
 * the composer (field and Send) always stays above the keyboard (iOS twin: EditorChatShortRoom). The transcript has no
 * minimum and gives its height up first; then the header becomes the one-line row (mark, last reply, size, ✕); then that
 * row goes; the Updated row (with Senko's Undo) and the chip go last.
 */
enum class EditorChatShortRoom {
    FULL, COMPACT, EXTRAS_ONLY, COMPOSER_ONLY;

    val showsExtras: Boolean get() = this != COMPOSER_ONLY
    val showsCompactRow: Boolean get() = this == COMPACT

    companion object {
        /**
         * [header] is the full header alone (without the grabber), as last measured while it showed; [compactRow] the
         * one-line row's height. All in the same unit as [height], the sheet's height.
         */
        fun resolve(height: Float, grabber: Float, header: Float, compactRow: Float, extras: Float, composer: Float): EditorChatShortRoom {
            val base = grabber + composer
            return when {
                base + header + extras <= height -> FULL
                base + compactRow + extras <= height -> COMPACT
                base + extras <= height -> EXTRAS_ONLY
                else -> COMPOSER_ONLY
            }
        }
    }
}

/** The phone sheet's three resting heights. */
enum class EditorChatDetent { COLLAPSED, HALF, FULL }

/**
 * The phone sheet's detent math (iOS twin: EditorChatSheetMetrics). The sheet hangs from the bottom of its container, so
 * every value is the sheet's height. All lengths are in the same unit (px or dp), velocity in that unit per second;
 * [density] is that unit's px per dp (1 for dp), so the dp thresholds of a short window ([isShort]) apply in px too.
 */
object EditorChatSheetMetrics {
    /** Faster than this a drag is a fling. */
    const val FLING_VELOCITY = 1000f

    /**
     * Below this much room (container less the top inset), in dp, the window is short: a landscape phone, Videos'
     * landscape arrangement. Every portrait phone has more, so their sheets are unchanged.
     */
    const val SHORT_WINDOW_HEIGHT = 480f

    /**
     * A short window's half leaves the transcript about three lines (this, in dp), or a third of what full leaves it when
     * that is less but at least one line, so full always shows clearly more.
     */
    const val SHORT_CONVERSATION_HEIGHT = 66f

    /** The window is short ([SHORT_WINDOW_HEIGHT]): the header is one row and half is [shortHalf]. */
    fun isShort(container: Float, topInset: Float, density: Float = 1f): Boolean = container - topInset < SHORT_WINDOW_HEIGHT * density

    /**
     * A short window's half: the fixed parts [full] shows ([fixed]: grabber, header or the one-line reply row, the extras
     * that fit and the composer) plus the transcript's share. When full itself leaves the transcript less than two [line]s,
     * half is full (there is nothing to expand to).
     */
    fun shortHalf(full: Float, fixed: Float, line: Float, density: Float = 1f): Float {
        val room = full - fixed
        if (room < 2 * line) return full
        return min(full, fixed + min(max(SHORT_CONVERSATION_HEIGHT * density, line), max(line, room / 3)))
    }

    /**
     * Collapsed is [collapsedHeight] (measured by the view); half is 50% of the container, raised to [halfFloor] when the
     * sheet's fixed parts and a readable transcript need more, never above full; full is the container less [topInset].
     * In a short window ([isShort]) half is [halfFloor] itself ([shortHalf] gives it), below full.
     */
    fun height(
        d: EditorChatDetent, container: Float, topInset: Float, collapsedHeight: Float, halfFloor: Float = 0f, density: Float = 1f,
    ): Float =
        when (d) {
            EditorChatDetent.COLLAPSED -> collapsedHeight
            EditorChatDetent.HALF ->
                if (isShort(container, topInset, density) && halfFloor > 0f) min(halfFloor, container - topInset)
                else min(max(container * 0.5f, halfFloor), container - topInset)
            EditorChatDetent.FULL -> container - topInset
        }

    /**
     * Where a drag ends. [offsetHeight] is the sheet's height when the finger lifts; [velocity] is positive downward. A
     * fling (|velocity| > 1000) goes one detent from the nearest, up or down as the finger moves; a slower drag goes to the
     * nearest detent height. A tie goes to the lower detent.
     */
    fun snap(
        offsetHeight: Float, velocity: Float, container: Float, topInset: Float, collapsedHeight: Float, halfFloor: Float = 0f,
        density: Float = 1f,
    ): EditorChatDetent {
        val all = EditorChatDetent.entries
        val heights = all.map { height(it, container, topInset, collapsedHeight, halfFloor, density) }
        var nearest = 0
        for (i in heights.indices) if (abs(heights[i] - offsetHeight) < abs(heights[nearest] - offsetHeight)) nearest = i
        if (abs(velocity) > FLING_VELOCITY) {
            // Up (negative) grows the sheet: collapsed, half, full.
            nearest = (nearest + if (velocity < 0) 1 else -1).coerceIn(0, all.size - 1)
        }
        return all[nearest]
    }

    /**
     * The height the sheet is drawn at for a finger that has taken it to [lifted]: it follows between the collapsed height
     * and [room] (the space above the keyboard) and resists past them. Never taller than [most], its container above the
     * keyboard: it grows into a top inset, and not at all where there is none, so it never covers a bar above it.
     */
    fun draggedHeight(lifted: Float, collapsedHeight: Float, room: Float, most: Float): Float =
        SenkoSettle.resisted(lifted, min(collapsedHeight, room), room).coerceIn(0f, max(0f, most))

    /** The part of the sheet above the keyboard: `min(height, max(0, container - keyboard - topInset))`. */
    fun visibleHeight(
        d: EditorChatDetent, container: Float, topInset: Float, collapsedHeight: Float, keyboard: Float, halfFloor: Float = 0f,
        density: Float = 1f,
    ): Float {
        val room = max(0f, container - keyboard - topInset)
        return min(height(d, container, topInset, collapsedHeight, halfFloor, density), room)
    }
}

/** Where the panel sits. */
sealed interface EditorChatPanelPlacement {
    /** The phone's three-detent sheet. */
    data object Sheet : EditorChatPanelPlacement

    /** A panel on the end edge of a tablet or unfolded phone, [widthDp] wide. */
    data class Side(val widthDp: Float) : EditorChatPanelPlacement

    /** A panel in the window area beyond a vertical hinge, from [startPx] to [endPx] (window x, start < end). */
    data class BeyondHinge(val startPx: Int, val endPx: Int) : EditorChatPanelPlacement

    /**
     * Fills the container the caller gives it (Code's Senko tab and pane): the side panel's content order with no detents,
     * grabber, size button or close, and it never collapses itself. [resolve] never returns it; only a caller's override
     * does (iOS twin: `.fill`).
     */
    data object Fill : EditorChatPanelPlacement

    companion object {
        /** The side panel's width: 30% of the window, kept to 360..420 dp. */
        fun sideWidth(windowWidthDp: Float): Float = (windowWidthDp * 0.3f).coerceIn(360f, 420f)

        /**
         * BeyondHinge when a vertical separating hinge range ([verticalHinge], window px, inclusive) is given: the area
         * after the hinge in reading order, that is right of it in LTR and left of it when [rtl]. Otherwise Side when the
         * window is two-pane sized (width >= 700 dp and height >= 480 dp, `chatUsesTwoPanes`), else Sheet.
         * [windowWidthPx] is only used with a hinge.
         */
        fun resolve(
            widthDp: Float, heightDp: Float, verticalHinge: IntRange?, windowWidthPx: Int = 0, rtl: Boolean = false,
        ): EditorChatPanelPlacement {
            if (verticalHinge != null) {
                return if (rtl) BeyondHinge(0, verticalHinge.first) else BeyondHinge(verticalHinge.last + 1, windowWidthPx)
            }
            return if (widthDp >= 700f && heightDp >= 480f) Side(sideWidth(widthDp)) else Sheet
        }
    }
}

/**
 * What a placement's container has besides the shared content (header, transcript, Updated with Undo, chip, composer):
 * the sheet's grabber, detents and size button, the close button, and whether Senko's first edit of a message collapses
 * it. iOS twin: the same rules in EditorChatPanel.swift.
 */
data class EditorChatPanelChrome(
    val grabber: Boolean,
    val detents: Boolean,
    val sizeButton: Boolean,
    val close: Boolean,
    val collapsesForEdits: Boolean,
) {
    companion object {
        fun of(placement: EditorChatPanelPlacement): EditorChatPanelChrome = when (placement) {
            EditorChatPanelPlacement.Sheet -> EditorChatPanelChrome(grabber = true, detents = true, sizeButton = true, close = true, collapsesForEdits = true)
            is EditorChatPanelPlacement.Side, is EditorChatPanelPlacement.BeyondHinge ->
                EditorChatPanelChrome(grabber = false, detents = false, sizeButton = false, close = true, collapsesForEdits = false)
            EditorChatPanelPlacement.Fill -> EditorChatPanelChrome(grabber = false, detents = false, sizeButton = false, close = false, collapsesForEdits = false)
        }
    }
}

/** When a caller's empty state shows in place of the transcript (iOS twin: the panel's empty-state condition). */
object EditorChatEmptySlot {
    /**
     * No messages, nothing running, and the chat's stored history already read ([loaded]), so a chat that has history
     * never flashes the empty state while it loads.
     */
    fun shows(messages: List<com.usesenko.app.ui.chat.ChatMessage>, streaming: Boolean, loaded: Boolean): Boolean =
        messages.isEmpty() && !streaming && loaded
}
