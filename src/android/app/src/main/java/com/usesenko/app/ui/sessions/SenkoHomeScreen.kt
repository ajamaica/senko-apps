package com.usesenko.app.ui.sessions

import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoMark
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.senkoCard
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.focusable
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.res.painterResource
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.clickable
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.automirrored.outlined.ViewSidebar
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.managed.installManagedModels
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import kotlinx.coroutines.launch
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.repeatOnLifecycle

/** Phone assistant Home and History share one interface. */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun SessionListScreen(
    chatRepository: ChatRepository,
    providerRepository: ProviderRepository,
    onSessionClick: (String) -> Unit,
    onNewChat: (String) -> Unit,
    onSettingsClick: () -> Unit,
    onAddProviderClick: () -> Unit = {},
    onOpenAIConnection: () -> Unit = {},
    onSelectModelsClick: () -> Unit = {},
    onTerminalClick: () -> Unit = {},
    onFilesClick: () -> Unit = {},
    onRootfsClick: () -> Unit = {},
    onScheduledTasksClick: () -> Unit = {},
    onPublishedAppsClick: () -> Unit = {},
    selectedSessionId: String? = null,
    draftPlaceholderId: String? = null,
    sidebar: Boolean = false,
    showsHistoryDrawer: Boolean = true,
    onHome: () -> Unit = {},
    onToggleSidebar: (() -> Unit)? = null,
) {
    val welcomeContext = LocalContext.current
    val welcomePrefs = remember { welcomeContext.getSharedPreferences("permission_welcome", 0) }
    var welcomeDone by remember { mutableStateOf(welcomePrefs.getBoolean("completed_v2", false)) }
    if (!welcomeDone && !sidebar) {
        com.usesenko.app.ui.onboarding.SenkoOnboarding {
            welcomePrefs.edit().putBoolean("completed_v2", true).apply()
            welcomeDone = true
        }
        return
    }
    val context = LocalContext.current
    val viewModel: SessionListViewModel = androidx.lifecycle.viewmodel.compose.viewModel(
        factory = SessionListViewModel.factory(chatRepository, providerRepository, context))
    val sessions by viewModel.allSessions.collectAsState()
    val config by providerRepository.config.collectAsState()
    val scope = rememberCoroutineScope()
    var settingUp by remember { mutableStateOf(true) }
    var setupError by remember { mutableStateOf<String?>(null) }
    var historyResetKey by remember { mutableIntStateOf(0) }
    val historyScaffold = rememberBottomSheetScaffoldState()
    val historySheet = historyScaffold.bottomSheetState
    val history = historySheet.currentValue == SheetValue.Expanded || historySheet.targetValue == SheetValue.Expanded
    val selectingHistory by viewModel.isSelecting.collectAsState()
    fun showHistory() {
        historyResetKey++
        viewModel.searchQuery.value = ""
        viewModel.isSearchActive.value = false
        viewModel.clearSelection()
        scope.launch { historySheet.expand() }
    }
    fun dismissHistory(after: () -> Unit = {}) {
        scope.launch {
            historySheet.partialExpand()
            viewModel.clearSelection()
            after()
        }
    }
    androidx.activity.compose.BackHandler(history && !selectingHistory) { dismissHistory() }
    // Keyed on settingUp: a successful Retry restores the session without changing config.
    val canStart = remember(config, settingUp) {
        homeCanStart(config, providerRepository.lastUsedEntryId, providerRepository::hasAnyCredential)
    }
    val homeFocus = remember { FocusRequester() }
    val keyboard = androidx.compose.ui.platform.LocalSoftwareKeyboardController.current
    val focusManager = androidx.compose.ui.platform.LocalFocusManager.current
    var historyWasExpanded by remember { mutableStateOf(false) }
    LaunchedEffect(historySheet.currentValue) {
        if (historySheet.currentValue == SheetValue.Expanded) historyWasExpanded = true
        else if (historySheet.currentValue == SheetValue.PartiallyExpanded && historyWasExpanded) {
            historyWasExpanded = false
            viewModel.clearSelection()
            focusManager.clearFocus()
            keyboard?.hide()
        }
    }
    LaunchedEffect(history) {
        viewModel.searchQuery.value = ""
        viewModel.isSearchActive.value = false
    }
    suspend fun prepare(retry: Boolean = false) {
        settingUp = true
        setupError = null
        try {
            val client = SenkoApiClient.get(context)
            if (client.authConfig().let { it.enabled && it.mode == "guest" }) {
                client.ensureGuestSession(manualRetry = retry)
                installManagedModels(providerRepository, client.bootstrap())
            }
            // The first launch makes the Senko session here, after the app came to the front.
            if (client.signedIn) com.usesenko.app.peoplechat.PeopleChatStore.get(context).start()
        } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled
        } catch (_: Exception) {
            setupError = context.getString(R.string.home_setup_error)
        } finally { settingUp = false }
    }
    LaunchedEffect(Unit) { prepare() }
    val mascot = remember { com.usesenko.app.managed.SenkoMascot.get(context) }
    val lifecycleOwner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    val inSidebar by rememberUpdatedState(sidebar)
    DisposableEffect(lifecycleOwner, mascot.enabled) {
        val onResume = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME && !inSidebar) mascot.onHomeVisible()
        }
        lifecycleOwner.lifecycle.addObserver(onResume)
        onDispose { lifecycleOwner.lifecycle.removeObserver(onResume) }
    }
    LaunchedEffect(history, selectedSessionId, sidebar) {
        if (!sidebar && !history && selectedSessionId == null) {
            // Keep initial focus off the first text field. Clearing focus alone lets
            // Android give it straight back to the composer when the window focuses.
            homeFocus.requestFocus()
            keyboard?.hide()
        }
    }
    fun start(text: String, voice: Boolean = false) {
        val id = viewModel.createNewSession() ?: return
        if (voice) com.usesenko.app.deeplink.DeepLinkCoordinator.setPendingChatAction(
            com.usesenko.app.deeplink.DeepLinkCoordinator.ChatAction.START_VOICE, id)
        if (text.isNotBlank()) ChatViewModelStore.stashPendingTransfer(
            ChatViewModelStore.PendingTransfer(inputText = text, attachments = emptyList(), targetId = id))
        onNewChat(id)
    }
    var showCamera by remember { mutableStateOf(false) }
    var showOffice by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
    if (showOffice) com.usesenko.app.office.ui.OfficeDocumentsScreen { showOffice = false }
    var showProduction by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
    if (showProduction) ProductionScreen(onTerminal = onTerminalClick) { showProduction = false }
    var showBrowser by remember { mutableStateOf(false) }
    // The chat list's Browser row opens the Home browser with Ask Senko's panel up (spec 2026-11-25 §4.1).
    var browserAsk by remember { mutableStateOf(false) }
    val browserPool = (context.applicationContext as com.usesenko.app.SenkoApp).homeBrowserTabPool
    androidx.compose.runtime.DisposableEffect(Unit) {
        com.usesenko.app.browser.ask.BrowserEditorDocuments.homeShown()
        onDispose { com.usesenko.app.browser.ask.BrowserEditorDocuments.homeGone() }
    }
    LaunchedEffect(Unit) {
        com.usesenko.app.browser.ask.BrowserEditorDocuments.askRequests.collect { asked ->
            if (asked != null && com.usesenko.app.browser.ask.BrowserEditorDocuments.takeAskRequest()) {
                browserPool.ensureTabForUI()
                browserAsk = true
                showBrowser = true
            }
        }
    }
    // Ask Senko's panel in the Home browser talks to the Browser chat on the Home tabs (spec 2026-11-25 §4.2).
    if (showBrowser) com.usesenko.app.ui.browser.BrowserSheet(
        tabPool = browserPool,
        onDismiss = { showBrowser = false; browserAsk = false },
        askTarget = com.usesenko.app.browser.ask.BrowserAskModel.Target.Home,
        onShowChats = if (sidebar) null else ({ showBrowser = false; browserAsk = false; showHistory() }),
        openAsk = browserAsk,
    )
    if (showCamera) com.usesenko.app.ui.camera.SenkoCameraScreen(
        canUseDraft = canStart,
        onClose = { showCamera = false },
        onUse = { prompt, attachment ->
            val id = viewModel.createNewSession()
            if (id != null) {
                ChatViewModelStore.stashPendingTransfer(ChatViewModelStore.PendingTransfer(prompt, listOf(attachment), id))
                showCamera = false
                onNewChat(id)
            }
        },
    )
    val ink = MaterialTheme.colorScheme.onBackground
    val tools = listOf(
        HomeTool(R.string.home_camera_title, R.string.home_camera_subtitle, R.drawable.home_camera) { showCamera = true },
        HomeTool(R.string.home_browser_title, R.string.home_browser_subtitle, R.drawable.home_browser) {
            browserPool.ensureTabForUI()
            showBrowser = true
        },
        HomeTool(R.string.home_files_title, R.string.home_files_subtitle, R.drawable.home_files, onFilesClick),
        HomeTool(R.string.home_voice_title, R.string.home_voice_subtitle, R.drawable.home_mic) {
            com.usesenko.app.ui.voice.VoiceSession.open = true
        },
        HomeTool(R.string.home_office_title, R.string.home_office_subtitle, R.drawable.home_doc) { showOffice = true },
        HomeTool(R.string.home_production_title,
            if (com.usesenko.app.code.core.CodeFeature.isEnabled) R.string.home_production_code_subtitle
            else R.string.home_production_subtitle, R.drawable.home_video) { showProduction = true },
    )
    if (sidebar) {
        Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding()) {
            Row(Modifier.fillMaxWidth().padding(start = SenkoSpace.s20, end = SenkoSpace.s16),
                verticalAlignment = Alignment.CenterVertically) {
                SenkoMark(size = SenkoIconSize.large, modifier = Modifier.bootMarkTarget())
                // style: exception (Brand marks and mascot: the "senko" wordmark keeps its drawn size and weight)
                Text("senko", Modifier.weight(1f).padding(start = SenkoSpace.s8).bootReveal(BootAnimation.Piece.Header), fontSize = 24.sp, fontWeight = FontWeight.Bold)
                SenkoIconButton(Icons.Outlined.Settings, stringResource(R.string.settings_title), onSettingsClick, selected = null,
                    modifier = Modifier.bootReveal(BootAnimation.Piece.Header))
                if (onToggleSidebar != null) {
                    SenkoCircleButton(Icons.AutoMirrored.Outlined.ViewSidebar, stringResource(R.string.chat_hide_sidebar), onToggleSidebar)
                }
            }
            SenkoHistory(viewModel, chatRepository, onSessionClick, { start("") },
                Modifier.weight(1f).imePadding().bootReveal(BootAnimation.Piece.Rest), activeSessionId = selectedSessionId,
                sidebarHeader = {
                    SidebarHomeRow(selectedSessionId == null, onHome, tools)
                })
        }
        return
    }
    val homeArtifacts = com.usesenko.app.ui.preview.rememberArtifactStore()
    val entryInteraction = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }
    val entryPressed by entryInteraction.collectIsPressedAsState()
    val entryScale by androidx.compose.animation.core.animateFloatAsState(
        if (entryPressed) com.usesenko.app.ui.theme.SenkoMotion.PRESS_SCALE else 1f,
        animationSpec = com.usesenko.app.ui.theme.senkoSpec(com.usesenko.app.ui.theme.SenkoMotion.QUICK), label = "homeEntryPress")
    // BottomSheetScaffold applies its modifier to the body only. Inset the
    // containing layout so the sheet and its drag handle also clear system bars.
    // The grip's label line: the body role at 1.4 times its size, measured so the grip grows with the text size.
    val historyLine = HISTORY_LINE_HEIGHT.em
    val historyMeasurer = androidx.compose.ui.text.rememberTextMeasurer()
    val historyLineStyle = SenkoType.body.copy(lineHeight = historyLine)
    // The latest chat, shown under "History" on the collapsed grip, which grows by that line.
    // An untitled chat is named by its last message.
    val historyPreview = remember(sessions) {
        sessions.maxByOrNull { it.updatedAt }?.let { latest ->
            listOf(latest.title, latest.lastMessage).firstNotNullOfOrNull { text ->
                text?.lineSequence()?.map { it.trim() }?.firstOrNull { it.isNotEmpty() }
            }
        }
    }
    val historyPreviewStyle = SenkoType.footnote
    val historyGripHeight = with(androidx.compose.ui.platform.LocalDensity.current) {
        maxOf(57.dp, historyMeasurer.measure("H", historyLineStyle).size.height.toDp() + SenkoSpace.s24) +
            if (historyPreview == null) 0.dp
            else historyMeasurer.measure("H", historyPreviewStyle).size.height.toDp() + SenkoSpace.s2
    }
    val publishedNotes = rememberSenkoPassingNoteState()
    // Clip the collapsed sheet’s list before it can peek through the navigation bar.
    Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).clipToBounds()) {
        BottomSheetScaffold(
            scaffoldState = historyScaffold,
            sheetPeekHeight = if (showsHistoryDrawer) historyGripHeight else 0.dp,
            sheetSwipeEnabled = showsHistoryDrawer,
            sheetMaxWidth = 680.dp,
            sheetShape = RoundedCornerShape(topStart = SenkoRadius.xl, topEnd = SenkoRadius.xl),
            sheetContainerColor = MaterialTheme.colorScheme.background,
            sheetDragHandle = {
                if (showsHistoryDrawer) Box(Modifier.bootReveal(BootAnimation.Piece.Rest)) {
                    HistoryGrip(history, historyGripHeight, historyLine, historyPreview) { if (history) dismissHistory() else showHistory() }
                }
            },
            sheetContent = {
                if (showsHistoryDrawer) SenkoHistory(viewModel, chatRepository,
                    onOpen = { id -> dismissHistory { onSessionClick(id) } },
                    onStartTask = { dismissHistory { start("") } },
                    modifier = Modifier.fillMaxWidth().fillMaxHeight().imePadding(), resetFiltersKey = historyResetKey,
                    performHistoryAction = { action -> dismissHistory(action) })
            },
            modifier = Modifier.focusRequester(homeFocus).focusable(),
            containerColor = MaterialTheme.colorScheme.background,
            topBar = {
                if (showsHistoryDrawer) Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                    Row(Modifier.widthIn(max = 680.dp).fillMaxWidth().padding(horizontal = SenkoSpace.s20),
                        verticalAlignment = Alignment.CenterVertically) {
                        SenkoMark(size = SenkoIconSize.large, modifier = Modifier.bootMarkTarget())
                        // style: exception (Brand marks and mascot: the "senko" wordmark keeps its drawn size, weight and tracking)
                        Text("senko", Modifier.weight(1f).padding(start = SenkoSpace.s8).bootReveal(BootAnimation.Piece.Header), fontSize = 27.sp,
                            fontWeight = FontWeight.Bold, letterSpacing = (-1.4).sp, color = ink)
                        Box(Modifier.bootReveal(BootAnimation.Piece.Header)) {
                            SenkoCircleButton(Icons.Outlined.Settings, stringResource(R.string.settings_title), onSettingsClick)
                        }
                    }
                }
            },
        ) { padding ->
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
            BoxWithConstraints(Modifier.widthIn(max = 680.dp).fillMaxSize().padding(padding).consumeWindowInsets(padding).imePadding()) {
                Column(Modifier.verticalScroll(rememberScrollState()).heightIn(min = maxHeight)
                    .padding(horizontal = SenkoSpace.s20).padding(bottom = SenkoSpace.s20), verticalArrangement = Arrangement.SpaceBetween) {
                Column {
                    Column {
                        val startTaskDescription = stringResource(R.string.home_start_task)
                        // Home is an entry point; Chat owns the only editable composer.
                        // style: exception (Brand marks and mascot: reserve the peeking mascot’s full height inside the scroll view)
                        Box(Modifier.fillMaxWidth().padding(top = if (mascot.enabled) 56.dp else SenkoSpace.s16).bootReveal(BootAnimation.Piece.RequestEntry)) {
                            Surface(
                                shape = RoundedCornerShape(SenkoRadius.xl), color = MaterialTheme.colorScheme.surfaceContainer,
                                border = androidx.compose.foundation.BorderStroke(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant),
                                // style: exception (Motion: the press scale of senkoPress, but this box also shrinks, at once, with animations removed)
                                modifier = Modifier.fillMaxWidth().graphicsLayer { scaleX = entryScale; scaleY = entryScale }) {
                                Column(Modifier.padding(start = SenkoSpace.s20, end = SenkoSpace.s12,
                                    top = SenkoSpace.s12, bottom = SenkoSpace.s12), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
                                    Box(Modifier.fillMaxWidth().heightIn(min = SenkoControl.hitArea)
                                        .clickable(enabled = canStart, interactionSource = entryInteraction, indication = null,
                                            role = androidx.compose.ui.semantics.Role.Button) { start("") }
                                        .semantics { contentDescription = startTaskDescription }, contentAlignment = Alignment.CenterStart) {
                                        Text(if (settingUp && !canStart) stringResource(R.string.home_getting_ready) else stringResource(R.string.home_ask_senko),
                                            style = SenkoType.display, color = if (canStart) ink else MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4, Alignment.End),
                                        verticalAlignment = Alignment.CenterVertically) {
                                        com.usesenko.app.ui.peoplechat.PeopleChatHomeEntry()
                                        SenkoIconButton(Icons.Outlined.MicNone, stringResource(R.string.voice_input_picker_title),
                                            { start("", voice = true) }, enabled = canStart, iconSize = SenkoIconSize.large)
                                        SenkoCircleButton(Icons.AutoMirrored.Outlined.ArrowForward, startTaskDescription,
                                            { start("") }, enabled = canStart, filled = true)
                                    }
                                }
                            }

                            if (mascot.enabled) androidx.compose.foundation.Image(
                                painter = mascot.eventImage?.let { androidx.compose.ui.graphics.painter.BitmapPainter(it) }
                                    ?: androidx.compose.ui.res.painterResource(R.drawable.senko_peeking),
                                contentDescription = null,
                                modifier = Modifier.align(Alignment.TopEnd)
                                    .padding(end = SenkoSpace.s20)
                                    .offset(y = (-52).dp)
                                    .size(width = 83.dp, height = 56.dp),
                            )
                        }
                        if (setupError != null && !canStart) {
                            Text(setupError!!, Modifier.padding(top = SenkoSpace.s12), style = SenkoType.body, color = MaterialTheme.colorScheme.error)
                            SenkoActionButton(stringResource(R.string.retry), Icons.Outlined.Refresh, { scope.launch { prepare(true) } },
                                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, modifier = Modifier.padding(top = SenkoSpace.s4))
                        }
                        if (!settingUp && !canStart && setupError == null) {
                            SenkoActionButton(stringResource(R.string.home_setup_ai_access), Icons.Outlined.Key, onAddProviderClick,
                                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, modifier = Modifier.padding(top = SenkoSpace.s4))
                        }
                    }
                    HomeTools(tools)
                    Column(Modifier.bootReveal(BootAnimation.Piece.Rest)) {
                        if (homeArtifacts.items.isNotEmpty()) {
                            com.usesenko.app.ui.preview.HomeArtifacts(homeArtifacts)
                        }
                        com.usesenko.app.publish.HomePublishedApps(onViewAll = onPublishedAppsClick, notes = publishedNotes)
                        val suggestionPrefs = remember { context.getSharedPreferences("suggestions", android.content.Context.MODE_PRIVATE) }
                        SenkoTaskShortcuts(canStart, start = { start(it) }, onUse = { task ->
                            com.usesenko.app.suggestions.TaskUseLog(suggestionPrefs).record(task.id)
                        })
                    }
                }
                Column(Modifier.padding(top = SenkoSpace.s24).bootReveal(BootAnimation.Piece.Rest)) {
                    com.usesenko.app.suggestions.SuggestionOptInCard(sessionCount = sessions.size)
                    com.usesenko.app.managed.SenkoSubscriptionCard(onOpenAIConnection, compact = true)
                    HomeReminders(canStart) { start("Schedule a reminder notification with android-notification. Ask me what to remember and when before scheduling it.") }
                }
                }
            }
            }
        }
        // Notes from Home's published apps (a link that could not be opened or shared), above the History grip.
        SenkoPassingNoteHost(publishedNotes, Modifier.align(Alignment.BottomCenter)
            .padding(bottom = (if (showsHistoryDrawer) historyGripHeight else 0.dp) + SenkoSpace.s24))
    }

}

/** Reads only Senko's scheduled notifications; opening Home never asks for permissions. */
@Composable
private fun HomeReminders(ready: Boolean, onAdd: () -> Unit) {
    val context = LocalContext.current
    var reminders by remember { mutableStateOf(emptyList<org.json.JSONObject>()) }
    var expanded by rememberSaveable { mutableStateOf(false) }
    val lifecycleOwner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    LaunchedEffect(lifecycleOwner) {
        lifecycleOwner.lifecycle.repeatOnLifecycle(androidx.lifecycle.Lifecycle.State.RESUMED) {
            while (true) {
                val entries = com.usesenko.app.offload.ScheduledNotificationStore(context).loadAll()
                reminders = (0 until entries.length()).map { entries.getJSONObject(it) }
                    .filter { it.optLong("trigger_at_ms") > System.currentTimeMillis() }
                    .sortedBy { it.optLong("trigger_at_ms") }
                kotlinx.coroutines.delay(15_000)
            }
        }
    }
    if (reminders.isEmpty()) return
    Column(Modifier.fillMaxWidth().padding(top = 12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.NotificationsNone, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary)
            Text(stringResource(R.string.home_reminders), Modifier.padding(start = 8.dp).weight(1f), style = MaterialTheme.typography.titleMedium)
            SenkoActionButton(stringResource(R.string.add), Icons.Outlined.Add, onAdd, kind = SenkoActionKind.Secondary,
                size = SenkoActionSize.Compact, enabled = ready)
        }
        Text(stringResource(R.string.home_scheduled_by_senko), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        (if (expanded) reminders else reminders.take(3)).forEach { reminder ->
            Column(Modifier.fillMaxWidth().padding(vertical = 12.dp)) {
                Text(reminder.optString("title").ifBlank { stringResource(R.string.reminder) }, maxLines = 2, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyLarge)
                Text(java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.MEDIUM, java.text.DateFormat.SHORT).format(java.util.Date(reminder.optLong("trigger_at_ms"))), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        if (reminders.size > 3) SenkoActionButton(
            if (expanded) stringResource(R.string.show_less) else stringResource(R.string.see_all_count, reminders.size),
            if (expanded) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore, { expanded = !expanded },
            kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
    }
}

/** The History grip's line height as a multiple of its `body` text (15 → 21, as before Style 1.0). */
private const val HISTORY_LINE_HEIGHT = 1.4f

/** The native persistent sheet owns dragging; this is its grip, not a swipe-trigger button. */
@Composable
private fun HistoryGrip(expanded: Boolean, collapsedHeight: androidx.compose.ui.unit.Dp, lineHeight: androidx.compose.ui.unit.TextUnit,
                        preview: String?, onToggle: () -> Unit) {
    val historyDescription = stringResource(if (expanded) R.string.close_history else R.string.open_history)
    val outline = MaterialTheme.colorScheme.outlineVariant
    Column(
        Modifier.fillMaxWidth().height(if (expanded) 48.dp else collapsedHeight)
            .drawBehind {
                val inset = SenkoBorder.hairline.toPx()
                val radius = SenkoRadius.xl.toPx()
                val edge = androidx.compose.ui.graphics.Path().apply {
                    moveTo(inset, size.height)
                    lineTo(inset, radius)
                    arcTo(androidx.compose.ui.geometry.Rect(inset, inset,
                        radius * 2 - inset, radius * 2 - inset), 180f, 90f, false)
                    lineTo(size.width - radius, inset)
                    arcTo(androidx.compose.ui.geometry.Rect(size.width - radius * 2 + inset, inset,
                        size.width - inset, radius * 2 - inset), 270f, 90f, false)
                    lineTo(size.width - inset, size.height)
                }
                drawPath(edge, outline, style = androidx.compose.ui.graphics.drawscope.Stroke(SenkoBorder.regular.toPx()))
            }.clickable(onClick = onToggle)
            .semantics { contentDescription = historyDescription }
            .padding(top = 8.dp, bottom = 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Surface(Modifier.size(width = 38.dp, height = 4.dp), shape = CircleShape,
            color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.4f)) {}
        if (!expanded) Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(SenkoSpace.s2)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                Icon(painterResource(R.drawable.home_history), null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(stringResource(R.string.history), style = SenkoType.body.copy(lineHeight = lineHeight),
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                com.usesenko.app.ui.peoplechat.PeopleChatUnreadDot()
            }
            if (preview != null) Text(preview, Modifier.padding(horizontal = SenkoSpace.s24), style = SenkoType.footnote,
                color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1,
                overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
        }
    }
}

@Composable
internal fun SidebarHomeRow(selected: Boolean, onHome: () -> Unit, tools: List<HomeTool>) {
    var showingApps by remember { mutableStateOf(false) }
    val scheme = MaterialTheme.colorScheme
    val fill = if (selected) scheme.primary.copy(alpha = SenkoOpacity.toneFill) else scheme.surfaceContainer
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(SenkoRadius.md)).background(fill),
        verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f).heightIn(min = SenkoControl.hitArea)
            .clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = onHome)
            .semantics { this.selected = selected }
            .padding(horizontal = SenkoSpace.s12), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.Home, null, Modifier.size(SenkoIconSize.large))
            Text(stringResource(R.string.home_title), Modifier.padding(start = SenkoSpace.s12), style = SenkoType.headlinePlain)
        }
        VerticalDivider(Modifier.height(SenkoIconSize.control), SenkoBorder.regular, scheme.outlineVariant)
        Box {
            SenkoIconButton(Icons.Outlined.GridView, stringResource(R.string.history_show_apps),
                { showingApps = true }, selected = null)
            SenkoMenu(showingApps, { showingApps = false }, alignEnd = true, minWidth = SenkoControl.hitArea * 6) {
                HomeTools(tools, compact = true, onDismiss = { showingApps = false })
            }
        }
    }
}

internal data class HomeTool(val title: Int, val subtitle: Int, val icon: Int, val onClick: () -> Unit)

@Composable
private fun HomeTools(tools: List<HomeTool>, compact: Boolean = false, onDismiss: () -> Unit = {}) {
    val stacked = LocalDensity.current.fontScale >= 1.5f
    val line = MaterialTheme.colorScheme.outlineVariant
    val surface = if (compact) Modifier.padding(vertical = SenkoSpace.s6)
        else Modifier.padding(vertical = SenkoSpace.s16).senkoCard(large = true)
    Column(Modifier.fillMaxWidth().bootReveal(BootAnimation.Piece.Tiles).then(surface)) {
        tools.chunked(if (stacked) 1 else 3).forEachIndexed { index, row ->
            if (index > 0) HorizontalDivider(Modifier.padding(horizontal = SenkoSpace.s16), SenkoBorder.regular, line)
            Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), verticalAlignment = Alignment.CenterVertically) {
                row.forEachIndexed { column, tool ->
                    if (column > 0) VerticalDivider(Modifier.height(if (compact) SenkoSpace.s32 else SenkoControl.hitArea), SenkoBorder.regular, line)
                    // In the launch animation each tile arrives a beat after the one before.
                    HomeToolEntry(tool, stacked, compact, Modifier.weight(1f).fillMaxHeight()
                        .bootReveal(BootAnimation.Piece.Tiles, tools.indexOf(tool)), onDismiss)
                }
            }
        }
    }
}

@Composable
private fun HomeToolEntry(tool: HomeTool, stacked: Boolean, compact: Boolean, modifier: Modifier, onDismiss: () -> Unit) {
    val hint = stringResource(tool.subtitle)
    val scale = LocalDensity.current.fontScale.coerceIn(1f, 2f)
    val icon = painterResource(tool.icon)
    val title = stringResource(tool.title)
    val style = SenkoType.emphasis(if (compact && !stacked) SenkoType.footnote else SenkoType.body)
    val entry = modifier.heightIn(min = SenkoControl.hitArea)
        .clickable(role = androidx.compose.ui.semantics.Role.Button) { onDismiss(); tool.onClick() }
        .semantics { contentDescription = hint }
        .padding(horizontal = if (stacked) SenkoSpace.s16 else SenkoSpace.s4, vertical = if (compact) SenkoSpace.s6 else SenkoSpace.s16)
    if (stacked) {
        Row(entry, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s16)) {
            Icon(icon, null, Modifier.size(SenkoIconSize.large * scale))
            Text(title, style = style)
        }
    } else {
        Column(entry, horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(if (compact) SenkoSpace.s4 else SenkoSpace.s8, Alignment.CenterVertically)) {
            Icon(icon, null, Modifier.size((if (compact) SenkoIconSize.control else SenkoIconSize.large) * scale))
            Text(title, style = style, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        }
    }
}
