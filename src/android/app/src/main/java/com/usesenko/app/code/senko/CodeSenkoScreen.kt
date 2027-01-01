package com.usesenko.app.code.senko

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import com.usesenko.app.SenkoApp
import com.usesenko.app.code.senko.cards.CodeApprovalBanner
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.editor.panel.EditorChatPanel
import com.usesenko.app.ui.editor.panel.EditorChatPanelPlacement

/**
 * The project's chat in Code: Senko's column on wide windows, or over the stage, with Minimize ([onMinimize]). The shared Ask Senko panel filling what
 * Code gives it ([EditorChatPanelPlacement.Fill]), with Code's empty state. The header, transcript, "Updated by Senko"
 * with Undo, the chip and the composer are all the shared panel's; Code adds no chat view of its own. The workspace owns
 * the chat ([com.usesenko.app.code.ui.CodeWorkspaceModel.senko]) and keeps it attached while the panel is away, so nothing
 * here closes it. Until the chat is there (the project still opening, no chat store) the pane shows a quiet spinner.
 * Its ids are the panel's under `code.senko` (`code.senko.panel`, `.field`, `.chip`, … from chat-panel-ids.json). iOS
 * twin: Code/Senko/CodeSenkoView.swift.
 */
@Composable
fun CodeSenkoScreen(host: CodeEditorHost, modifier: Modifier = Modifier, onMinimize: (() -> Unit)? = null) {
    val app = LocalContext.current.applicationContext as? SenkoApp
    val chats = app?.chatRepositoryOrNull
    val providers = app?.providerRepositoryOrNull
    val vm by host.chat.vm.collectAsState()
    // Composed only once the workspace has the chat: the panel's own open is then a no-op, so it never races the
    // workspace's (which carries the scripted model in tests).
    if (app == null || chats == null || providers == null || vm == null) {
        CodeSenkoLoading(modifier)
        return
    }
    val request by host.agentTools.broker.current.collectAsState()
    Column(modifier) {
        // An approval shows as the card on its tool row; while that card is off screen (the person scrolled away from it)
        // the banner says Senko waits, and Review brings the card back.
        val cardShown = request?.let { (it.cardId ?: it.toolUseId) in host.approvalsOnScreen } ?: true
        // A new card takes a moment to lay out and come on screen: the banner waits that long before it shows.
        var bannerDue by remember { mutableStateOf(false) }
        LaunchedEffect(request, cardShown) {
            bannerDue = false
            if (request != null && !cardShown) {
                kotlinx.coroutines.delay(BANNER_DELAY_MS)
                bannerDue = true
            }
        }
        request?.let { shown -> if (bannerDue && !cardShown) CodeApprovalBanner(shown, onReview = { host.reviewApproval() }) }
        EditorChatPanel(
            session = host.chat, state = host.state, idPrefix = ID_PREFIX, chatRepository = chats, providerRepository = providers,
            memoryRepository = runCatching { app.memoryRepository }.getOrNull(), skillRepository = app.skillRepositoryOrNull,
            mcpRepository = runCatching { app.mcpRepository }.getOrNull(),
            // Ask Senko only puts the panel away; the workspace lets the chat go as it closes.
            onClose = {}, modifier = Modifier.weight(1f), verticalHinge = null,
            placement = EditorChatPanelPlacement.Fill,
            emptyState = { CodeSenkoEmptyState(host) },
            onMinimize = onMinimize,
        )
    }
}

/** How long a waiting card may take to come on screen before the panel's banner shows. */
private const val BANNER_DELAY_MS = 600L

/** The panel's ids: `code.senko.panel`, `code.senko.field`, … */
private const val ID_PREFIX = "code.senko"

/** The Senko pane before its chat exists: a quiet spinner (`code.senko.loading`) while the project opens. */
@Composable
fun CodeSenkoLoading(modifier: Modifier = Modifier) {
    Box(modifier.fillMaxSize().background(MaterialTheme.colorScheme.background), contentAlignment = Alignment.Center) {
        SenkoSpinner(modifier = Modifier.testTag("code.senko.loading"))
    }
}
