package com.usesenko.app.ui.chat

import android.app.Activity
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandHorizontally
import androidx.compose.animation.shrinkHorizontally
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.foundation.clickable
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import com.usesenko.app.terminal.SenkoOpenRecord
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import com.usesenko.app.R
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.MCPRepository
import com.usesenko.app.data.repository.MemoryRepository
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.data.repository.SkillRepository
import com.usesenko.app.deeplink.DeepLinkCoordinator
import com.usesenko.app.diagnostics.HangDetector
import com.usesenko.app.diagnostics.PerfLongCtx
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.managed.SenkoAllowanceNotice
import com.usesenko.app.managed.SenkoSubscriptionSheet
import com.usesenko.app.sandbox.SandboxKernel
import com.usesenko.app.terminal.RecordWebOpen
import com.usesenko.app.terminal.SenkoOpenUrlBroker
import com.usesenko.app.ui.components.RecordBrowserDialog
import com.usesenko.app.ui.components.RecordChipList
import com.usesenko.app.ui.components.RecordLinkChips
import com.usesenko.app.ui.components.RecordRefusedNote
import com.usesenko.app.ui.preview.RecordProfiles
import com.usesenko.app.ui.chat.screen.ChatLinks
import com.usesenko.app.ui.chat.screen.ChatScreenGates
import com.usesenko.app.ui.chat.screen.DraftIntake
import com.usesenko.app.webhooks.WebhookOrigin
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.components.SenkoBanner
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.SenkoPassingNoteState
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.security.AppLock
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull

/**
 * One chat: the conversation, the composer, the top bar and everything they open.
 *
 * The ViewModel comes from a per-session store ([ChatViewModelStore]) so it, its scope and its
 * list position survive rotation and leaving the screen; it is released only when the session is
 * deleted. This composable wires the screen's pieces together; their rules live in ui/chat/screen.
 *
 * @param isTwoPane shown beside the session list: no back arrow (the list is already there).
 * @param onToggleSidebar shows / hides the session list in two panes; takes the back arrow's slot.
 * @param onNewChat the menu's New Chat: a fresh draft replacing this chat.
 * @param onOpenTerminalWithCommand the terminal with [String] at its prompt (a shell tool's sheet).
 * @param onMoveToSession after the draft was stashed for the chosen chat.
 * @param onPreviewAttachment a non-image file opened from a bubble, a chip or a link.
 * @param onModelGroupsClick the model picker's Model Groups "Edit".
 */
@Composable
fun ChatScreen(
    sessionId: String,
    chatRepository: ChatRepository,
    providerRepository: ProviderRepository,
    memoryRepository: MemoryRepository? = null,
    skillRepository: SkillRepository? = null,
    mcpRepository: MCPRepository? = null,
    onBack: () -> Unit,
    isTwoPane: Boolean = false,
    onToggleSidebar: (() -> Unit)? = null,
    sidebarCollapsed: Boolean = false,
    onNewChat: () -> Unit = {},
    onOpenTerminal: () -> Unit = {},
    onOpenTerminalWithCommand: (String) -> Unit = {},
    onMoveToSession: (String) -> Unit = {},
    onBrowseChatFiles: () -> Unit = {},
    onPreviewAttachment: (com.usesenko.app.ui.sandbox.FileItem) -> Unit = {},
    onModelGroupsClick: () -> Unit = {},
) {
    val keyboard = LocalSoftwareKeyboardController.current
    val focus = LocalFocusManager.current
    val viewModel = rememberChatViewModel(sessionId, chatRepository, providerRepository, memoryRepository, skillRepository, mcpRepository)
    val ui = rememberChatScreenUi(sessionId)
    val snackbar = remember { SnackbarHostState() }
    val notes = rememberSenkoPassingNoteState()

    var subscriptionPlans by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(sessionId) { SenkoAllowanceNotice.events.collect { subscriptionPlans = true } }
    if (subscriptionPlans) SenkoSubscriptionSheet(allowanceReached = true) { subscriptionPlans = false }

    ChatShareBufferIntakeEffect(sessionId = sessionId, viewModel = viewModel, notes = notes)
    ChatScreenLifecycle(sessionId, viewModel)
    ChatMovedDraftIntake(sessionId, viewModel)

    // "/clear" asks for the same confirmation as the menu.
    val clearRequested by viewModel.clearChatConfirmRequested.collectAsState()
    LaunchedEffect(clearRequested) {
        if (clearRequested) {
            ui.clearChatDialog.value = true
            viewModel.ackClearChatConfirmRequest()
        }
    }
    AgentPermissionRequests()

    // New drafts take the keyboard once per process; keyed on the session because two panes reuse
    // this screen. A theme, font or size change doesn't reopen a keyboard the user had closed.
    LaunchedEffect(sessionId) {
        if (!ChatScreenGates.wantsDraftFocus(sessionId)) return@LaunchedEffect
        delay(ChatScreenGates.AUTO_FOCUS_DELAY_MS)
        when (val skipped = ui.focusComposer()) {
            null -> ChatScreenGates.noteDraftFocused(sessionId)
            else -> AppLogger.debug("ChatScrollFollow", "auto-focus skipped: FocusRequester not attached (likely activity recreate / theme switch): $skipped")
        }
    }
    ChatSnackbarEffects(viewModel, snackbar)
    PinnedHtmlPreviewIntake(sessionId, ui, notes)
    val selectedTool by viewModel.selectedToolDetailId.collectAsState()

    // The list, the composer, their scroll and send rules and the transcript's CompositionLocals.
    CompositionLocalProvider(LocalSenkoPassingNotes provides notes) {
        ChatConversationHost(sessionId, viewModel, ui, onPreviewAttachment) {
            // A shell tool's senko-open URL opens like a tapped link, unless the terminal shows its own preview.
            val record by SenkoOpenUrlBroker.pendingRecord.collectAsState()
            val terminalShowing by SenkoOpenUrlBroker.terminalVisible.collectAsState()
            val linkContext = LocalContext.current
            val chipScope = rememberCoroutineScope()
            LaunchedEffect(record, terminalShowing) {
                val pending = record ?: return@LaunchedEffect
                if (terminalShowing) return@LaunchedEffect
                val onScreen = viewModel.currentSessionId
                val scheme = pending.url.substringBefore(':')
                // A web record never gets the user's cookies: a private preview, or only a chip the user taps (RecordWebOpen).
                val userPage = RecordWebOpen.userPageShowing(ui.previewUrl, ui.previewFromRecord, ui.htmlPreview?.fromRecord)
                if (SenkoOpenUrlBroker.isWebScheme(scheme)) when (RecordWebOpen.mode(fromRecord = true, RecordWebOpen.opensPrivately(RecordProfiles.support(), RecordProfiles.hasRoom()), userPageShowing = userPage)) {
                    RecordWebOpen.Mode.ISOLATED -> { ui.previewFromRecord = true; ui.previewIsolated = true; ui.previewOverflow = false; ui.previewUrl = pending.url }
                    else -> RecordChipList.add(ui.recordChips, pending.url)
                }
                // Only the chat whose run printed a file record opens it, as the very file the walk checked.
                else if (!SenkoOpenRecord.opensHere(pending.sessionId, onScreen)) {
                    runCatching { android.util.Log.i("ChatScreen", "file record from another chat dropped count=1") }
                } else if (RecordWebOpen.fileRecordWaits(userPage)) RecordChipList.add(ui.recordChips, pending.url)
                else withContext(Dispatchers.IO) { ChatLinkResolver.guestRecordAction(pending.url, onScreen, linkContext) }
                    ?.let { openFile(it.item, true) }
                SenkoOpenUrlBroker.consume()
            }
            Scaffold(
                containerColor = ChatColors.background,
                contentWindowInsets = WindowInsets(0),
                topBar = {
                    ChatTopBar(
                        ui = ui, viewModel = viewModel, chrome = chrome,
                        isTwoPane = isTwoPane, sidebarCollapsed = sidebarCollapsed,
                        hasSkills = skillRepository != null, hasMcps = mcpRepository != null, hasMemory = memoryRepository != null,
                        actions = ChatTopBarActions(onBack, onToggleSidebar, onNewChat, onOpenTerminal, onBrowseChatFiles),
                    )
                },
                snackbarHost = { SnackbarHost(snackbar) },
            ) { padding ->
                BoxWithConstraints(Modifier.fillMaxSize().padding(padding).imePadding()) {
                    val paneWidthDp = maxWidth.value
                    val docked = ChatScreenGates.docksToolPanel(paneWidthDp)
                    Row(Modifier.fillMaxSize()) {
                        Box(Modifier.weight(1f).fillMaxHeight().onGloballyPositioned { ui.paneWidthPx = it.size.width }) {
                            Column(Modifier.fillMaxSize()) {
                                // Scrolling the transcript by hand puts the keyboard away, even a hardware one's focus.
                                LaunchedEffect(scroll.dragging.value) {
                                    if (scroll.dragging.value) {
                                        keyboard?.hide()
                                        focus.clearFocus()
                                    }
                                }
                                val waitSession = ChatViewModelStore.rememberPersistedId(sessionId)
                                // "Waiting · resumes 3:40 PM" while this chat has waits; a tap lists them with Cancel.
                                val waits = if (ChatScreenGates.isDraft(waitSession)) emptyList() else rememberSessionWaits(waitSession)
                                if (waits.isNotEmpty()) {
                                    var waitsOpen by remember(waitSession) { mutableStateOf(false) }
                                    Column(Modifier.fillMaxWidth().clickable { waitsOpen = !waitsOpen }) {
                                        SenkoBanner(waitLine(LocalContext.current, waits.first()), icon = { Icon(waitIcon(waits.first()), null) }, tag = "chat.wait") {}
                                        if (waitsOpen) WaitList(waitSession, waits)
                                    }
                                }
                                Box(Modifier.weight(1f)) {
                                    ChatMessageList(
                                        sessionId = sessionId, viewModel = viewModel, ui = ui, scroll = scroll, chrome = chrome,
                                        toolBlocks = toolBlocks, dockedTools = docked,
                                        actions = ChatListActions(onOpenTerminalWithCommand, onPreviewAttachment),
                                    )
                                    ChatEmptyHint(viewModel)
                                    // Copied, exported and could-not-open notes from the conversation and the composer.
                                    SenkoPassingNoteHost(notes, Modifier.align(Alignment.BottomCenter).padding(bottom = SenkoSpace.s16))
                                    // A record's page where the WebView has no private profiles: opened only by the user's tap.
                                    RecordRefusedNote(viewModel.currentSessionId, Modifier.align(Alignment.TopCenter))
                                    ui.recordAskBrowser?.let { url ->
                                        RecordBrowserDialog(url, onOpen = { ui.recordAskBrowser = null; viewModel.openBrowserSheetForUrl(url) },
                                            onDismiss = { ui.recordAskBrowser = null })
                                    }
                                    RecordLinkChips(ui.recordChips, Modifier.align(Alignment.BottomStart),
                                        browserSession = RecordWebOpen.chipSaysBrowserSession(RecordProfiles.support())) { url ->
                                        if (SenkoOpenUrlBroker.isWebScheme(url.substringBefore(':'))) {
                                            when (RecordWebOpen.chipOpen(RecordProfiles.support(), RecordProfiles.hasRoom())) {
                                                RecordWebOpen.ChipOpen.PRIVATE -> { ui.previewFromRecord = true; ui.previewIsolated = true; ui.previewOverflow = false; ui.previewUrl = url }
                                                RecordWebOpen.ChipOpen.OVERFLOW -> { ui.previewFromRecord = true; ui.previewIsolated = true; ui.previewOverflow = true; ui.previewUrl = url }
                                                RecordWebOpen.ChipOpen.ASK_BROWSER -> ui.recordAskBrowser = url
                                                RecordWebOpen.ChipOpen.SHARED_PREVIEW -> { ui.previewFromRecord = true; ui.previewIsolated = false; ui.previewOverflow = false; ui.previewUrl = url }
                                            }
                                        } else chipScope.launch {
                                            // A file record's chip opens the file as the record would have, walked again now.
                                            val onScreen = viewModel.currentSessionId
                                            withContext(Dispatchers.IO) { ChatLinkResolver.guestRecordAction(url, onScreen, linkContext) }?.let { openFile(it.item, true) }
                                        }
                                    }
                                }
                                ChatComposerArea(
                                    sessionId = sessionId, viewModel = viewModel, providerRepository = providerRepository, ui = ui, scroll = scroll,
                                    hooks = hooks,
                                    onPreviewAttachment = onPreviewAttachment,
                                    coroutineScope = coroutineScope,
                                )
                                ChatScreenDialogs(sessionId, viewModel, chatRepository, ui, onNewChat, onMoveToSession)
                            }
                            // Messages fade into the background under the bar.
                            Box(
                                Modifier.align(Alignment.TopCenter).fillMaxWidth().height(6.dp)
                                    .background(Brush.verticalGradient(listOf(ChatColors.background, ChatColors.background.copy(alpha = 0f)))),
                            )
                        }
                        DockedToolPanel(docked && selectedTool != null && toolBlocks.any { it.id == selectedTool }, paneWidthDp, viewModel, toolBlocks, selectedTool, onOpenTerminalWithCommand)
                    }
                }
            }
            ChatScreenSheets(sessionId, viewModel, ui, providerRepository, memoryRepository, skillRepository, mcpRepository, onModelGroupsClick)
        }
    }
}

/** The ViewModel lives in the session's process-wide store, not in the navigation entry. */
@Composable
private fun rememberChatViewModel(
    sessionId: String,
    chatRepository: ChatRepository,
    providerRepository: ProviderRepository,
    memoryRepository: MemoryRepository?,
    skillRepository: SkillRepository?,
    mcpRepository: MCPRepository?,
): ChatViewModel {
    val appContext = LocalContext.current.applicationContext
    return viewModel(
        viewModelStoreOwner = ChatViewModelStore.ownerFor(sessionId),
        factory = ChatViewModel.factory(sessionId, chatRepository, providerRepository, appContext, memoryRepository, skillRepository, mcpRepository),
    )
}

/** On a wide pane the tool sheet docks beside the chat (the "Computer" panel). */
@Composable
private fun DockedToolPanel(
    visible: Boolean,
    maxWidthDp: Float,
    viewModel: ChatViewModel,
    toolBlocks: List<AssistantBlock>,
    selectedTool: String?,
    onOpenTerminalWithCommand: (String) -> Unit,
) {
    val reduceMotion = LocalReduceMotion.current
    AnimatedVisibility(
        visible = visible,
        enter = SenkoMotion.enter(reduceMotion) { expandHorizontally(expandFrom = Alignment.End, animationSpec = SenkoMotion.tween(SenkoMotion.STANDARD)) },
        exit = SenkoMotion.exit(reduceMotion) { shrinkHorizontally(shrinkTowards = Alignment.End, animationSpec = SenkoMotion.tween(SenkoMotion.STANDARD)) },
    ) {
        Surface(
            modifier = Modifier.width(ChatScreenGates.toolPanelWidthDp(maxWidthDp).dp).fillMaxHeight().padding(SenkoSpace.s12),
            shape = RoundedCornerShape(SenkoRadius.lg),
            color = ChatColors.background,
            border = BorderStroke(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant),
        ) {
            ToolDetailSheet(
                toolBlocks = toolBlocks,
                initialIndex = toolBlocks.indexOfFirst { it.id == selectedTool }.coerceAtLeast(0),
                onDismiss = { viewModel.closeToolDetail() },
                onOpenTerminalWithCommand = onOpenTerminalWithCommand,
                onOpenBrowserForUrl = { viewModel.openBrowserSheetForUrl(it) },
                isDocked = true,
            )
        }
    }
}

/**
 * Marks this chat active while it is on screen (`senko-config session.*` targets it), logs mount
 * markers, releases the hang breaker after ten quiet seconds, and on leaving (not on a
 * configuration change) drops a session that a settings toggle created but that never got a message.
 */
@Composable
private fun ChatScreenLifecycle(sessionId: String, viewModel: ChatViewModel) {
    val context = LocalContext.current
    val app = context.applicationContext
    DisposableEffect(sessionId) {
        ChatViewModelStore.setActiveSession(sessionId)
        println("[T-HANG-DIAG] ChatScreen MOUNT session=$sessionId hangCount=" + HangDetector.currentHangCount(app))
        PerfLongCtx.step(sessionId, "chatScreen.mount")
        onDispose {
            println("[T-HANG-DIAG] ChatScreen UNMOUNT session=$sessionId")
            ChatViewModelStore.clearActiveSession(sessionId)
            if ((context as? Activity)?.isChangingConfigurations != true) viewModel.cleanupIfEmptyOnExit()
        }
    }
    LaunchedEffect(sessionId) {
        delay(ChatScreenGates.HEALTHY_TICK_MS)
        HangDetector.markHealthyTick()
    }
}

private const val MODEL_WAIT_MS = 3_000L

/** A draft moved here from another chat ("Move to…"): its text after ours, its files replacing ours. */
@Composable
private fun ChatMovedDraftIntake(sessionId: String, viewModel: ChatViewModel) {
    LaunchedEffect(sessionId) {
        // Only a stash addressed to this chat is handed over (stale ones are dropped).
        val transfer = ChatViewModelStore.consumePendingTransfer(sessionId) ?: return@LaunchedEffect
        AppLogger.info("ChatScreen", "[MoveTo] draining transfer into session=$sessionId text=${transfer.inputText.length}ch attachments=${transfer.attachments.size}")
        transfer.source?.let { viewModel.pendingSource = it }
        // Kept until its turn is sent: at once here, or later when the person sends.
        transfer.webhookEventId?.let { viewModel.pendingWebhook = WebhookOrigin(it, transfer.webhookTaskId, transfer.sourceNote) }
        // Held behind App Lock: a locked app only fills the composer, and nothing runs before unlock.
        var unlocked = false
        AppLock.whenUnlocked { unlocked = true }
        if (transfer.sendOnArrival && unlocked) {
            // A cold launch can reach here before the provider config has loaded.
            withTimeoutOrNull(MODEL_WAIT_MS) { while (viewModel.currentProvider == null) delay(100) }
        }
        if (DraftIntake.sendsOnArrival(transfer.sendOnArrival, viewModel.currentProvider != null, unlocked)) {
            DraftIntake.sendSteps(transfer.attachments, transfer.sourceNote, transfer.inputText).forEach { step ->
                when (step) {
                    is DraftIntake.SendStep.Attach -> viewModel.addAttachment(step.attachment)
                    is DraftIntake.SendStep.Note -> viewModel.pendingTurnSourceNote = step.note
                    is DraftIntake.SendStep.Send -> viewModel.sendMessage(step.text)
                }
            }
            return@LaunchedEffect
        }
        viewModel.clearAttachments()
        DraftIntake.withMovedText(viewModel.inputText.value, transfer.inputText)?.let(viewModel::setInputText)
        transfer.attachments.forEach(viewModel::addAttachment)
        transfer.sourceNote?.let { viewModel.pendingTurnSourceNote = it }
        viewModel.markShareInjected()
        if (transfer.fromOutside) viewModel.markDraftFromOutside()
    }
}

/** A pinned home-screen shortcut to a chat's HTML page opens it once this chat is on screen. */
@Composable
private fun PinnedHtmlPreviewIntake(sessionId: String, ui: ChatScreenUi, notes: SenkoPassingNoteState) {
    val context = LocalContext.current
    LaunchedEffect(sessionId) {
        val pending = DeepLinkCoordinator.pendingHtmlPreview.value ?: return@LaunchedEffect
        // Another chat's shortcut stays pending for that chat.
        val path = ChatLinks.pinnedHtmlPath(pending.sessionId, sessionId, pending.resourcePath) ?: return@LaunchedEffect
        DeepLinkCoordinator.consumePendingHtmlPreview()
        val file = SandboxKernel.resolveSessionHostPath(pending.sessionId, path, context.applicationContext)
        if (file == null || !file.isFile) {
            AppLogger.warning("ChatScreen", "pinned HTML preview path missing: $path")
            // Said out loud, or the Home Screen shortcut looks like it only opened the chat.
            notes.show(context.getString(R.string.webapp_source_missing), Icons.Outlined.ErrorOutline, SenkoMotion.TOAST_LONG.toLong())
            return@LaunchedEffect
        }
        ui.openHtml(context.applicationContext, file, pending.title, pending.sessionId)
    }
}

/** Errors without a reply to carry them, and image-budget notices, as snackbars. */
@Composable
internal fun ChatSnackbarEffects(viewModel: ChatViewModel, snackbar: SnackbarHostState) {
    val context = LocalContext.current
    val error by viewModel.error.collectAsState()
    LaunchedEffect(viewModel, error) {
        error?.let {
            snackbar.showSnackbar(it)
            viewModel.clearError()
        }
    }
    // Composer-side: images compressed or dropped to fit before the provider would refuse them.
    LaunchedEffect(viewModel) {
        viewModel.imageBudgetEvent.collect { ev ->
            if (ev.compressedCount > 0) snackbar.showSnackbar(context.getString(R.string.image_budget_compressed, ev.compressedCount))
            if (ev.droppedCount > 0) snackbar.showSnackbar(context.getString(R.string.image_budget_total_exceeded))
        }
    }
    // Request-side: older images folded into text placeholders to fit the request cap.
    LaunchedEffect(viewModel) {
        viewModel.requestBudgetEvent.collect { plan ->
            if (plan.droppedCount > 0) snackbar.showSnackbar(context.getString(R.string.image_budget_request_elided, plan.droppedCount))
        }
    }
}
