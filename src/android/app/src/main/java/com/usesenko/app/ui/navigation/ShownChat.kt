package com.usesenko.app.ui.navigation

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * The chat whose screen is on display. The split scaffold keeps its selection outside the nav back
 * stack, so a chat picked on Home never appears as a route; the pane reports it here instead, and
 * MainActivity mirrors it into the foreground service's presence.
 *
 * Each pane holds its own token. During a navigation two panes can show the same chat, so the one
 * leaving must not clear the one arriving: the newest pane still on display wins.
 */
internal object ShownChat {
    class Token internal constructor(val sessionId: String)

    private val panes = ArrayList<Token>()
    private val shown = MutableStateFlow<String?>(null)
    val id: StateFlow<String?> = shown.asStateFlow()

    fun show(sessionId: String): Token = synchronized(panes) {
        Token(sessionId).also {
            panes += it
            shown.value = sessionId
        }
    }

    fun hide(token: Token) = synchronized(panes) {
        panes.remove(token)
        shown.value = panes.lastOrNull()?.sessionId
    }
}
