package com.usesenko.app.ui.editor.panel

import com.usesenko.app.ui.components.SenkoSpinner
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.chat.ChatViewModel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

/*
 * Ask Senko minimized while Senko works (the Browser and the five editors alike): the app's Ask button wears a turning ring
 * around its mark and says "Working…"; a tap brings the panel back, its Stop in reach.
 */

private val NO_CHAT: StateFlow<ChatViewModel?> = MutableStateFlow(null)
private val NOT_STREAMING: StateFlow<Boolean> = MutableStateFlow(false)

/** The panel is [minimized] and [session]'s chat is answering. Follows the chat as state, so the button recomposes. */
@Composable
fun askSenkoWorking(minimized: Boolean, session: EditorChatSession?): Boolean {
    val vm = (session?.vm ?: NO_CHAT).collectAsState().value
    val streaming = (vm?.isStreaming ?: NOT_STREAMING).collectAsState().value
    return minimized && streaming
}

/** An editor's [askSenkoWorking]: its panel is minimized while the chat answers. */
@Composable
fun askSenkoWorking(panel: EditorAskPanel<*>): Boolean = askSenkoWorking(panel.isMinimized, panel.session)

/** The Ask button's state while [working]: "Working…" (string `browser_ask_working`). */
@Composable
fun Modifier.askSenkoWorkingState(working: Boolean): Modifier {
    val text = stringResource(R.string.browser_ask_working)
    return semantics { if (working) stateDescription = text }
}

/**
 * The Ask button's mark ([content]) with, while [working], a [ringSize] ring turning around it. The ring takes no room, so
 * the button keeps its size; it may draw past the mark, inside the button.
 */
@Composable
fun AskSenkoWorkingRing(
    working: Boolean,
    ringSize: Dp = 38.dp,
    color: Color = MaterialTheme.colorScheme.primary,
    content: @Composable () -> Unit,
) {
    Box(contentAlignment = Alignment.Center) {
        if (working) {
            SenkoSpinner(ringSize, color, Modifier.matchParentSize().wrapContentSize(unbounded = true).requiredSize(ringSize))
        }
        content()
    }
}
