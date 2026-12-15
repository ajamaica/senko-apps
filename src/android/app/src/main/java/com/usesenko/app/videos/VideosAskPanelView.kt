package com.usesenko.app.videos

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import com.usesenko.app.ui.editor.panel.EditorChatPanel
import com.usesenko.app.ui.editor.panel.EditorChatSettings

/**
 * Ask Senko's panel on the open video project (phase 4): the shared chat panel on the project's own chat, its ids under
 * `videos.ask`. [verticalHinge] (window px) puts it beyond the hinge; without one it is the phone's sheet or the side
 * column, as the window's size gives it (EditorChatPanelPlacement). [onCollapsedTop] hears where the collapsed sheet rests,
 * so landscape keeps the transport above it. Its close (or the app going to the background) tells the model the panel went.
 * "Open AI Settings" opens Settings › Providers, then the project closes (saved), as Photos'. iOS twin: VideosScreen.askPanel.
 */
@Composable
internal fun VideosAskPanelView(model: VideosModel, verticalHinge: IntRange?, modifier: Modifier = Modifier, onCollapsedTop: ((Float) -> Unit)? = null) {
    val context = LocalContext.current
    val app = context.applicationContext as? com.usesenko.app.SenkoApp
    val session = model.askPanel.session
    val host = model.askPanel.host
    val chats = app?.chatRepositoryOrNull
    val providers = app?.providerRepositoryOrNull
    if (session == null || host == null || app == null || chats == null || providers == null) {
        // Nothing to show (no chat store, safe mode): the panel counts as closed, so Back isn't swallowed by it.
        LaunchedEffect(Unit) { model.askPanel.closed() }
        return
    }
    val vm by session.vm.collectAsState()
    LaunchedEffect(vm) { vm?.let(model::prepareAskChat) }
    EditorChatPanel(
        session = session, state = host.state, idPrefix = "videos.ask", chatRepository = chats, providerRepository = providers,
        memoryRepository = runCatching { app.memoryRepository }.getOrNull(), skillRepository = app.skillRepositoryOrNull,
        mcpRepository = runCatching { app.mcpRepository }.getOrNull(),
        onClose = { model.askPanel.closed() }, modifier = modifier, verticalHinge = verticalHinge, onMinimize = { model.minimizeAsk() },
        onOpenSettings = {
            EditorChatSettings.open(context)
            model.close()
        },
        onCollapsedTop = onCollapsedTop,
    )
}
