package com.usesenko.app.ui.chat

import androidx.compose.material.icons.outlined.Autorenew
import androidx.compose.material.icons.outlined.Compress
import androidx.compose.material.icons.automirrored.outlined.Send
import com.usesenko.app.ui.report.ContentReportSheet
import android.content.Context
import android.net.Uri
import androidx.lifecycle.viewModelScope
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import com.usesenko.app.browser.ask.BrowserAskModel
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.MCPRepository
import com.usesenko.app.data.repository.MemoryRepository
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.data.repository.SkillRepository
import com.usesenko.app.office.OfficeLinks
import com.usesenko.app.office.editor.OfficeEditorActivity
import com.usesenko.app.office.sheets.SheetsActivity
import com.usesenko.app.publish.PublishedApps
import com.usesenko.app.ui.browser.BrowserExternalSchemeHandler
import com.usesenko.app.ui.browser.BrowserSheet
import com.usesenko.app.ui.chat.screen.ChatDialog
import com.usesenko.app.ui.chat.screen.ChatDialogs
import com.usesenko.app.ui.chat.screen.ChatLinks
import com.usesenko.app.ui.chat.screen.DialogButton
import com.usesenko.app.ui.chat.screen.DialogEffect
import com.usesenko.app.ui.chat.screen.MarkdownGallery
import com.usesenko.app.ui.chat.screen.MoveDraft
import com.usesenko.app.ui.chat.screen.MoveDraftEffects
import com.usesenko.app.ui.chat.screen.SandboxOpen
import com.usesenko.app.ui.components.ImageGalleryItem
import com.usesenko.app.ui.components.ImageGalleryViewer
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import com.usesenko.app.ui.components.UrlPreviewSheet
import com.usesenko.app.ui.media.SenkoFullscreenVideoPlayer
import com.usesenko.app.ui.preview.WebPreviewBottomSheet
import com.usesenko.app.ui.preview.WebPreviewFullscreenScreen
import com.usesenko.app.ui.preview.WebViewHolder
import com.usesenko.app.ui.sandbox.FileItem
import com.usesenko.app.webapp.AddToHomeSheet
import com.usesenko.app.webapp.WebAppSource
import java.io.File

// ─── Links ─────────────────────────────────────────────────────────────────────────────────────

/** Opens a local HTML file in the immersive preview, keeping the WebView when it already shows it. */
internal fun ChatScreenUi.openHtml(appContext: Context, file: File, title: String, sessionId: String? = null, fromRecord: Boolean = false,
                                   linksGated: () -> Boolean = { false }) {
    if (isReleased) return
    val url = Uri.fromFile(file).toString()
    val current = htmlPreview?.holder
    // A record's page never inherits an open preview the user started (its navigation rules differ).
    val holder = if (current != null && current.safeUrl() == url && !fromRecord) current else {
        current?.destroy()
        WebViewHolder(appContext, url, sessionId, fromRecord, linksGated = linksGated)
    }
    htmlPreview = ChatScreenUi.HtmlPreview(holder, title, fullscreen = false, fromRecord = fromRecord)
}

/**
 * Where a tapped link goes: senko:// deep links, sandbox files (Docs, Sheets, the gallery, the video
 * player, the HTML preview, or the file screen), other schemes to their app, the web to a preview.
 */
@Composable
internal fun rememberChatLinkHandler(ui: ChatScreenUi, viewModel: ChatViewModel, onPreviewAttachment: (FileItem) -> Unit): (String) -> Unit {
    val context = LocalContext.current
    val openFile = rememberChatFileOpener(ui, viewModel, onPreviewAttachment)
    return remember(viewModel, openFile) {
        // A Code project's conversation hands the app none of the links that reach it (ChatLinkGate), terminal links
        // included: decided by its stored kind, failing closed, before anything below runs.
        { link -> ChatLinkGate.hand(link, viewModel.viewModelScope, { viewModel.isCodeConversation() }) { url ->
            // This chat's session resolves senko://attachments/… (not the last booted shell's mounts).
            when (val action = ChatLinkResolver.resolve(url, viewModel.currentSessionId, context)) {
                is ChatLinkAction.DeepLink -> ChatLinkResolver.dispatchDeepLink(context, url)
                is ChatLinkAction.SandboxFile -> openFile(action.item, false)
                is ChatLinkAction.ExternalApp -> BrowserExternalSchemeHandler.handle(context, action.url, BrowserExternalSchemeHandler.Origin.USER_INITIATED)
                is ChatLinkAction.Web -> { ui.previewFromRecord = false; ui.previewIsolated = false; ui.previewOverflow = false; ui.previewUrl = action.url }
            }
        }; Unit }
    }
}

/**
 * Opens a chat file as it is, by the [FileItem]'s own path: Docs, Sheets, the gallery, the video
 * player, the HTML preview or the file screen. A guest record's file comes here directly
 * ([ChatLinkResolver.guestRecordAction]), never through [ChatLinkResolver.resolve].
 */
@Composable
internal fun rememberChatFileOpener(ui: ChatScreenUi, viewModel: ChatViewModel, onPreviewAttachment: (FileItem) -> Unit): (FileItem, Boolean) -> Unit {
    val context = LocalContext.current
    return remember(viewModel) {
        { item, fromRecord ->
            val document = OfficeLinks.editableDocument(context, item.file)
            val sheet = if (document == null) OfficeLinks.editableSheet(context, item.file) else null
            when (ChatLinks.sandboxOpen(document != null, sheet != null, item.isImageFile, item.isVideoFile, item.isHtmlFile)) {
                SandboxOpen.DOCS -> context.startActivity(OfficeEditorActivity.intent(context, document!!))
                SandboxOpen.SHEETS -> context.startActivity(SheetsActivity.intent(context, sheet!!))
                SandboxOpen.GALLERY -> ui.imageGallery.value = listOf(ImageGalleryItem(model = item.file, caption = item.name)) to 0
                SandboxOpen.VIDEO -> ui.videoFile = item.file
                // A page a record opened is the agent's: its navigations never count as the user's.
                SandboxOpen.HTML_PREVIEW -> ui.openHtml(context.applicationContext, item.file, item.name, viewModel.currentSessionId, fromRecord,
                    linksGated = { viewModel.linksGated })
                // Through the NavHost so the preview gets the activity's edge-to-edge window.
                SandboxOpen.FILE_PREVIEW -> onPreviewAttachment(item)
            }
        }
    }
}

/** An inline markdown image tap opens the pager over the loaded replies' images ([MarkdownGallery]). */
@Composable
internal fun rememberMarkdownImageTap(ui: ChatScreenUi, messages: List<ChatMessage>, sessionId: String, openUrl: (String) -> Unit): (String, String) -> Unit {
    val context = LocalContext.current
    return remember(messages, sessionId) {
        { messageId, url ->
            val images = MarkdownGallery.images(messages)
            if (images.isEmpty()) {
                // Not in the loaded window (compacted, deleted): still show the tapped image.
                openUrl(url)
            } else {
                // Resolved to host files once here, not by Coil on every page swipe.
                val pages = images.map { ImageGalleryItem(model = resolveMdMediaFile(context, it.source, sessionId) ?: it.source, caption = it.title) }
                ui.imageGallery.value = pages to MarkdownGallery.startIndex(images, messageId, url)
            }
        }
    }
}

// ─── Dialogs ───────────────────────────────────────────────────────────────────────────────────

private fun runDialog(dialog: ChatDialog, button: DialogButton, close: () -> Unit, viewModel: ChatViewModel, onNewChat: () -> Unit, deleteTarget: String?) {
    for (effect in ChatDialogs.press(dialog, button)) when (effect) {
        DialogEffect.Close -> close()
        DialogEffect.CancelCompactBeforeSend -> viewModel.cancelCompactBeforeSend()
        is DialogEffect.CompactAndSend -> if (effect.enableAutoCompact) viewModel.compactAndSendPending(alsoEnableAutoCompact = true) else viewModel.compactAndSendPending()
        DialogEffect.SendWithoutCompacting -> viewModel.sendPendingWithoutCompacting()
        DialogEffect.ClearChat -> viewModel.clearChat()
        DialogEffect.ClearInput -> viewModel.setInputText("")
        DialogEffect.DeleteFromMessage -> deleteTarget?.let(viewModel::deleteFromMessage)
        DialogEffect.CancelStream -> viewModel.cancelStream()
        DialogEffect.NewChat -> onNewChat()
        DialogEffect.EnableEnhancedCache -> viewModel.confirmAndEnableEnhancedCache()
    }
}

/**
 * A send over the compact threshold with auto-compact off parks the message and asks (iOS "Context Near Capacity"):
 * compact and send, send anyway, or compact and turn auto-compact on; dismissing puts the message back. The chat screen
 * and the editor's Ask Senko panel both show it.
 */
/** A chat confirmation, drawn by the caller's [SenkoDialog]; every outcome, outside tap included, goes through runDialog. */
internal class ChatPrompt(val title: String, val text: String, val actions: List<SenkoDialogAction>, val onDismiss: () -> Unit)

/** The parked send's question, or null when none is asked. */
@Composable
internal fun compactBeforeSendPrompt(viewModel: ChatViewModel, onNewChat: () -> Unit = {}): ChatPrompt? {
    val compactPrompt by viewModel.showCompactBeforeSendPrompt.collectAsState()
    if (!compactPrompt) return null
    val press = { b: DialogButton -> runDialog(ChatDialog.COMPACT_BEFORE_SEND, b, {}, viewModel, onNewChat, null) }
    return ChatPrompt(
        title = stringResource(R.string.context_near_capacity_title),
        text = stringResource(R.string.context_near_capacity_message),
        actions = listOf(
            SenkoDialogAction(stringResource(R.string.context_send_anyway), Icons.AutoMirrored.Outlined.Send) { press(DialogButton.DISMISS) },
            SenkoDialogAction(stringResource(R.string.context_compact_and_send), Icons.Outlined.Compress, SenkoActionKind.Primary) { press(DialogButton.CONFIRM) },
            SenkoDialogAction(stringResource(R.string.context_compact_and_enable_auto), Icons.Outlined.Autorenew) { press(DialogButton.NEUTRAL) },
        ),
        onDismiss = { press(DialogButton.OUTSIDE) },
    )
}

/** A confirm-or-cancel prompt whose confirm is destructive; Cancel counts as dismissing. */
@Composable
private fun destructivePrompt(press: (DialogButton) -> Unit, title: String, body: String, confirm: String) = ChatPrompt(
    title = title,
    text = body,
    actions = listOf(
        SenkoDialogAction(stringResource(R.string.cancel), Icons.Outlined.Close) { press(DialogButton.OUTSIDE) },
        SenkoDialogAction(confirm, Icons.Outlined.Delete, SenkoActionKind.Destructive) { press(DialogButton.CONFIRM) },
    ),
    onDismiss = { press(DialogButton.OUTSIDE) },
)

/** Draws [prompt]. */
@Composable
internal fun ShowChatPrompt(prompt: ChatPrompt?) {
    if (prompt != null) SenkoDialog(prompt.title, prompt.text, prompt.actions, prompt.onDismiss)
}

/** The draft-moving sheet and the screen's confirmations, in the conversation column. */
@Composable
internal fun ChatScreenDialogs(
    sessionId: String,
    viewModel: ChatViewModel,
    chatRepository: ChatRepository,
    ui: ChatScreenUi,
    onNewChat: () -> Unit,
    onMoveToSession: (String) -> Unit,
) {
    if (ui.moveSheet.value) {
        MoveToSessionSheet(
            currentSessionId = sessionId,
            chatRepository = chatRepository,
            onDismiss = { ui.moveSheet.value = false },
            onSelect = { target ->
                MoveDraft.choose(target, object : MoveDraftEffects {
                    // Bound to its target so no other chat can take it.
                    override fun stash(targetId: String) {
                        ChatViewModelStore.stashPendingTransfer(
                            ChatViewModelStore.PendingTransfer.moved(
                                viewModel.inputText.value, viewModel.attachments.value, targetId,
                                viewModel.pendingTurnSourceNote, viewModel.pendingWebhook,
                            ),
                        )
                        // Theirs now: a later message here is neither noted nor counted as the event.
                        viewModel.pendingTurnSourceNote = null
                        viewModel.pendingWebhook = null
                    }
                    override fun clearInput() = viewModel.setInputText("")
                    override fun clearAttachments() = viewModel.clearAttachments()
                    override fun clearShareFlag() = viewModel.clearShareInjectedFlag()
                    override fun closeSheet() { ui.moveSheet.value = false }
                    override fun navigate(targetId: String) = onMoveToSession(targetId)
                })
            },
        )
    }
    ShowChatPrompt(compactBeforeSendPrompt(viewModel, onNewChat))
    // Clears messages, agent history and compact markers; the session, its files and attachments stay.
    if (ui.clearChatDialog.value) {
        val press = { b: DialogButton -> runDialog(ChatDialog.CLEAR_CHAT, b, { ui.clearChatDialog.value = false }, viewModel, onNewChat, null) }
        ShowChatPrompt(destructivePrompt(press, stringResource(R.string.chat_menu_clear_chat), stringResource(R.string.chat_clear_dialog_body), stringResource(R.string.chat_clear_dialog_confirm)))
    }
    ui.deleteFromHereTarget?.let { target ->
        val messages by viewModel.uiMessages.collectAsState()
        // Counted from the live list, so it stays right if the chat grew meanwhile.
        val count = remember(target, messages) { ChatDialogs.deleteFromHereCount(messages, target) }
        val press = { b: DialogButton -> runDialog(ChatDialog.DELETE_FROM_HERE, b, { ui.deleteFromHereTarget = null }, viewModel, onNewChat, target) }
        ShowChatPrompt(
            destructivePrompt(
                press,
                stringResource(R.string.chat_longpress_delete_from_here),
                pluralStringResource(R.plurals.chat_delete_from_here_dialog_body, count, count),
                stringResource(R.string.chat_delete_from_here_confirm),
            ),
        )
    }
    if (ui.newChatStopDialog.value) {
        val press = { b: DialogButton -> runDialog(ChatDialog.NEW_CHAT_STOP, b, { ui.newChatStopDialog.value = false }, viewModel, onNewChat, null) }
        ShowChatPrompt(
            destructivePrompt(
                press,
                stringResource(R.string.chat_menu_new_chat),
                stringResource(R.string.chat_new_chat_stop_dialog_body),
                stringResource(R.string.chat_new_chat_stop_dialog_confirm),
            ),
        )
    }
    // The one-time extra-billing notice before Enhanced Cache's first enable.
    if (ui.enhancedCacheDialog.value) {
        val press = { b: DialogButton -> runDialog(ChatDialog.ENHANCED_CACHE, b, { ui.enhancedCacheDialog.value = false }, viewModel, onNewChat, null) }
        SenkoDialog(
            title = stringResource(R.string.chat_menu_enhanced_cache),
            text = stringResource(R.string.enhanced_cache_dialog_body),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.cancel), Icons.Outlined.Close) { press(DialogButton.OUTSIDE) },
                SenkoDialogAction(stringResource(R.string.enhanced_cache_dialog_confirm), Icons.Outlined.Check, SenkoActionKind.Primary) { press(DialogButton.CONFIRM) },
            ),
            onDismiss = { press(DialogButton.OUTSIDE) },
        )
    }
}

// ─── Screen-level sheets and previews ──────────────────────────────────────────────────────────

/** Sheets and previews hosted above the whole screen, so they outlive the rows that opened them. */
@Composable
internal fun ChatScreenSheets(
    sessionId: String,
    viewModel: ChatViewModel,
    ui: ChatScreenUi,
    providerRepository: ProviderRepository,
    memoryRepository: MemoryRepository?,
    skillRepository: SkillRepository?,
    mcpRepository: MCPRepository?,
    onModelGroupsClick: (() -> Unit)?,
) {
    val browser by viewModel.showBrowserSheet.collectAsState()
    if (browser) {
        // Ask Senko here lends the browser's tools to this chat (tools-only, spec 2026-11-25 §4.1). Not from an editor's
        // panel: that chat is already the editor's.
        val chatAsk = remember(viewModel) { BrowserAskModel.Target.Chat(viewModel) }
        BrowserSheet(
            tabPool = viewModel.browserTabPool,
            onDismiss = { viewModel.dismissBrowserSheet() },
            // Nor from a Code project's conversation, wherever it is shown: the browser's tools are not the project's.
            askTarget = if (viewModel.isEmbedded || viewModel.isCodeConversationNow) null else chatAsk,
        )
    }
    if (ui.tokenUsageSheet.value) TokenUsageSheet(viewModel = viewModel, onDismiss = { ui.tokenUsageSheet.value = false })
    val memorySheet by viewModel.showMemorySheet.collectAsState()
    val memoryRecords by viewModel.memoryToolRecords.collectAsState()
    if (memorySheet && memoryRepository != null) {
        SessionMemorySheet(
            memoryRepository = memoryRepository,
            toolRecords = memoryRecords,
            onDismiss = { viewModel.dismissMemorySheet() },
            onRevokeRecord = { viewModel.revokeMemoryRecord(it) },
            onSaveRecord = { record, content -> viewModel.replaceMemoryRecord(record, content) },
        )
    }
    if (ui.skillsSheet.value && skillRepository != null) {
        SessionSkillsSheet(skillRepository = skillRepository, sessionId = sessionId, onDismiss = { ui.skillsSheet.value = false })
    }
    if (ui.mcpsSheet.value && mcpRepository != null) {
        SessionMcpsSheet(mcpRepository = mcpRepository, sessionId = sessionId, onDismiss = { ui.mcpsSheet.value = false })
    }
    ChatModelPickerHost(onModelGroupsClick = onModelGroupsClick, providerRepository = providerRepository, showModelPickerState = ui.modelPicker, viewModel = viewModel)
    ui.previewUrl?.let { url ->
        val context = LocalContext.current
        UrlPreviewSheet(url = url, fromRecord = ui.previewFromRecord, isolated = ui.previewIsolated, overflow = ui.previewOverflow,
            // A Code conversation's preview (or one whose kind isn't known yet): page links never open Senko itself;
            // every other chat as on main. Read when a link is used.
            linksGated = { viewModel.linksGated },
            // A published app (a card the agent made, or a link to it) is the guest's page: no third-party cookies.
            thirdPartyCookies = !PublishedApps.isPublishedApp(context, url),
            onOpenInBrowser = { address -> ui.previewUrl = null; viewModel.openBrowserSheetForUrl(address) },
            onDismiss = { ui.previewUrl = null })
    }
    // One WebView through the sheet ↔ fullscreen switch, so the page never reloads (iOS WebPreviewSheet).
    ui.htmlPreview?.let { preview ->
        val close = {
            preview.holder.destroy()
            ui.htmlPreview = null
        }
        if (preview.fullscreen) {
            WebPreviewFullscreenScreen(
                holder = preview.holder,
                fallbackTitle = preview.title,
                sessionId = sessionId,
                onOpenInBrowser = { address -> close(); viewModel.openBrowserSheetForUrl(address) },
                onCollapseToSheet = {
                    preview.holder.detach()
                    ui.htmlPreview = ChatScreenUi.HtmlPreview(preview.holder, preview.title, fullscreen = false, fromRecord = preview.fromRecord)
                },
                onDismiss = close,
            )
        } else {
            WebPreviewBottomSheet(
                holder = preview.holder,
                fallbackTitle = preview.title,
                pinSessionId = sessionId,
                onOpenInBrowser = { address -> close(); viewModel.openBrowserSheetForUrl(address) },
                onExpandFullscreen = {
                    preview.holder.detach()
                    ui.htmlPreview = ChatScreenUi.HtmlPreview(preview.holder, preview.title, fullscreen = true, fromRecord = preview.fromRecord)
                },
                onDismiss = close,
            )
        }
    }
    ui.imageGallery.value?.let { (items, start) ->
        ImageGalleryViewer(items = items, startIndex = start, onDismiss = { ui.imageGallery.value = null }, reportModel = viewModel.modelName.value)
    }
    ui.contentReport.value?.let { draft -> ContentReportSheet(draft, onDismiss = { ui.contentReport.value = null }) }
    // The fullscreen player starts on its own (the inline VideoView showed black until tapped).
    ui.videoFile?.let { file -> SenkoFullscreenVideoPlayer(file = file, onDismiss = { ui.videoFile = null }) }
    ui.webAppTarget.value?.let { target ->
        AddToHomeSheet(
            source = WebAppSource.ChatAttachment(uri = target.uri, fileName = target.fileName, sessionId = sessionId, sessionTitle = null),
            onDismiss = { ui.webAppTarget.value = null },
        )
    }
}
