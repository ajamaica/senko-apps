package com.usesenko.app.images.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.platform.LocalContext
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.ui.editor.panel.EditorChatPanel
import com.usesenko.app.ui.editor.panel.EditorChatSettings

/**
 * Ask Senko's panel on the open image (phase 4): the shared chat panel on the image's own chat, its ids under
 * `images.ask`. [verticalHinge] (window px) puts it beyond the hinge; without one it is the phone's sheet or the side
 * column, as the window's size gives it (EditorChatPanelPlacement). Its close (or the app going to the background) tells
 * the model the panel went. "Open AI Settings" opens Settings › Providers, then the image closes (saved), as Slides'.
 * iOS twin: ImagesEditorView.askPanel.
 */
@Composable
internal fun ImagesAskPanelView(model: ImagesModel, verticalHinge: IntRange?) {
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
    DisposableEffect(model) { onDispose { model.askSheetTop = null } }
    val vm by session.vm.collectAsState()
    LaunchedEffect(vm) { vm?.let(model::prepareAskChat) }
    EditorChatPanel(
        session = session, state = host.state, idPrefix = "images.ask", chatRepository = chats, providerRepository = providers,
        memoryRepository = runCatching { app.memoryRepository }.getOrNull(), skillRepository = app.skillRepositoryOrNull,
        mcpRepository = runCatching { app.mcpRepository }.getOrNull(),
        onClose = { model.askPanel.closed() }, verticalHinge = verticalHinge, onMinimize = { model.minimizeAsk() },
        onSheetTop = { model.askSheetTop = it },
        onOpenSettings = {
            EditorChatSettings.open(context)
            model.close()
        },
    )
}
