package com.usesenko.app.ui.chat.core

import com.usesenko.app.ui.chat.ChatMessage

/**
 * The tail window the chat list renders for very long sessions.
 *
 * The ViewModel keeps every message; the screen only gets the newest
 * [cap] of them once a session is long. Short sessions are passed through
 * as the SAME list instance so Compose sees identity-equal snapshots.
 */
internal object MessageWindow {

    /** Rows shown when a long session opens. */
    const val INITIAL_CAP = 200

    /** Rows added per "load older" request. */
    const val STEP = 100

    /** Sessions at or below this size are never windowed. */
    const val LONG_SESSION = 300

    /**
     * The rows to render: internal bridge rows removed (a new list is built
     * only when one is present), then the newest [cap] rows of a long
     * session, copied so no live subList view escapes into UI state.
     */
    fun visible(all: List<ChatMessage>, cap: Int): List<ChatMessage> {
        val shown = if (all.any { it.isInternalBridge }) all.filterNot { it.isInternalBridge } else all
        if (shown.size <= LONG_SESSION || shown.size <= cap) return shown
        return ArrayList(shown.subList(shown.size - cap, shown.size))
    }

    /**
     * Whether older rows exist above the window. Measured on the unfiltered
     * size, exactly as before the rewrite.
     */
    fun hasOlder(totalCount: Int, cap: Int): Boolean = totalCount > LONG_SESSION && totalCount > cap

    /** The cap after one "load older" request, or null when it would not change. */
    fun grown(totalCount: Int, cap: Int): Int? {
        if (totalCount <= LONG_SESSION) return null
        val next = minOf(cap + STEP, totalCount)
        return next.takeIf { it != cap }
    }
}
