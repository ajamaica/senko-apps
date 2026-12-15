package com.usesenko.app.ui.settings

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/**
 * The order a list shows while one of its rows is dragged. Each row the dragged one passes moves
 * it here only; the saved order is written once, when the row is let go, and not at all when it
 * is let go where it began.
 */
@Stable
internal class DragOrder {
    private var started: List<String>? = null
    private var draft by mutableStateOf<List<String>?>(null)

    /** The ids to draw: the drag's order while a row is held, else [saved]. */
    fun shown(saved: List<String>): List<String> = draft ?: saved

    /** The row [fromId] passes [toId]. */
    fun move(saved: List<String>, fromId: String, toId: String) {
        val base = draft ?: saved.distinct().also { started = it }
        draft = reorderedMembers(base, fromId, toId) ?: base
    }

    /**
     * The row is let go: [write] gets the order it reached, unless nothing moved or the page is not started (a drag
     * ended by the page leaving or being recreated is discarded, and the list shows the stored order again).
     */
    fun releaseTo(pageStarted: Boolean, write: (List<String>) -> Unit) {
        val order = release() ?: return
        if (pageStarted) write(order)
    }

    /** The row is let go: the order to write, or null when nothing moved. Ends the drag. */
    fun release(): List<String>? {
        val result = draft?.takeIf { it != started }
        draft = null
        started = null
        return result
    }
}

/**
 * An action a page runs at most once, such as a Save or an Add that also leaves the page: a quick second tap
 * before the page has gone does nothing.
 */
internal class OnceAction {
    private var done = false

    fun run(action: () -> Unit) {
        if (done) return
        done = true
        action()
    }
}
