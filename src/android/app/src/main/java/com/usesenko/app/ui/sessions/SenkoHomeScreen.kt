package com.usesenko.app.ui.sessions

import com.usesenko.app.ui.components.SenkoIconButton
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.ui.draw.clip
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
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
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
    LaunchedEffect(history, selectedSessionId) {
        if (!history && selectedSessionId == null) {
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
    // Held outside this screen: rotating moves Home between layouts and would drop local state.
    if (com.usesenko.app.ui.voice.VoiceSession.open) com.usesenko.app.ui.voice.SenkoVoiceScreen { com.usesenko.app.ui.voice.VoiceSession.close() }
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
    val accent = MaterialTheme.colorScheme.primary
    val homeArtifacts = com.usesenko.app.ui.preview.rememberArtifactStore()
    val entryInteraction = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }
    val entryPressed by entryInteraction.collectIsPressedAsState()
    val entryScale by androidx.compose.animation.core.animateFloatAsState(
        if (entryPressed) 0.975f else 1f,
        animationSpec = com.usesenko.app.ui.theme.senkoSpec(com.usesenko.app.ui.theme.SenkoMotion.QUICK), label = "homeEntryPress")
    if (sidebar) {
        Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding()) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(androidx.compose.ui.res.painterResource(com.usesenko.app.R.drawable.senko_mark), null, Modifier.size(SenkoIconSize.large), tint = accent)
                // style: exception (Brand marks and mascot: the "senko" wordmark keeps its drawn size and weight)
                Text("senko", Modifier.weight(1f).padding(start = SenkoSpace.s10), fontSize = 24.sp, fontWeight = FontWeight.Bold)
                SenkoIconButton(Icons.Outlined.Settings, stringResource(R.string.settings_title), onSettingsClick, selected = null)
            }
            // A sidebar row back to Home: ember glyph and label, the full width of the column.
            Row(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s16).heightIn(min = SenkoControl.hitArea).clip(CircleShape)
                .clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = onHome)
                .padding(horizontal = SenkoSpace.s12), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.Home, null, Modifier.size(SenkoIconSize.control), tint = accent)
                Text(stringResource(R.string.home_title), Modifier.weight(1f).padding(start = SenkoSpace.s12),
                    style = SenkoType.emphasis(SenkoType.body), color = accent)
            }
            SenkoHistory(viewModel, chatRepository, onSessionClick, { start("") },
                Modifier.weight(1f).imePadding(), sidebar = true, activeSessionId = selectedSessionId)
        }
        return
    }
    // BottomSheetScaffold applies its modifier to the body only. Inset the
    // containing layout so the sheet and its drag handle also clear system bars.
    // The grip's label line: the body role at 1.4 times its size, measured so the grip grows with the text size.
    val historyLine = HISTORY_LINE_HEIGHT.em
    val historyMeasurer = androidx.compose.ui.text.rememberTextMeasurer()
    val historyLineStyle = SenkoType.body.copy(lineHeight = historyLine)
    val historyGripHeight = maxOf(57.dp, with(androidx.compose.ui.platform.LocalDensity.current) {
        historyMeasurer.measure("H", historyLineStyle).size.height.toDp()
    } + SenkoSpace.s24)
    val publishedNotes = rememberSenkoPassingNoteState()
    Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
        BottomSheetScaffold(
            scaffoldState = historyScaffold,
            sheetPeekHeight = if (showsHistoryDrawer) historyGripHeight else 0.dp,
            sheetSwipeEnabled = showsHistoryDrawer,
            sheetMaxWidth = 680.dp,
            sheetShape = RoundedCornerShape(topStart = SenkoRadius.xl, topEnd = SenkoRadius.xl),
            sheetContainerColor = MaterialTheme.colorScheme.background,
            sheetDragHandle = { if (showsHistoryDrawer) HistoryGrip(history, historyGripHeight, historyLine) { if (history) dismissHistory() else showHistory() } },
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
                if (showsHistoryDrawer) Row(Modifier.fillMaxWidth().heightIn(min = 58.dp).padding(horizontal = 22.dp), verticalAlignment = Alignment.CenterVertically) {
                    // style: exception (Brand marks and mascot: the Senko mark beside the wordmark, its drawn size)
                    Icon(painterResource(R.drawable.senko_mark), null, Modifier.size(28.dp), tint = accent)
                    // style: exception (Brand marks and mascot: the "senko" wordmark keeps its drawn size, weight and tracking)
                    Text("senko", Modifier.weight(1f).padding(start = SenkoSpace.s10), fontSize = 27.sp, fontWeight = FontWeight.Bold, letterSpacing = (-1.4).sp, color = ink)
                    SenkoIconButton(stringResource(R.string.settings_title), onSettingsClick, selected = null) {
                        Icon(painterResource(R.drawable.home_settings), null, Modifier.size(SenkoIconSize.large), tint = ink)
                    }
                }
            },
        ) { padding ->
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
            BoxWithConstraints(Modifier.widthIn(max = 680.dp).fillMaxSize().padding(padding).consumeWindowInsets(padding).imePadding()) {
                Column(Modifier.verticalScroll(rememberScrollState()).heightIn(min = maxHeight)
                    .padding(horizontal = 22.dp).padding(bottom = 18.dp), verticalArrangement = Arrangement.SpaceBetween) {
                Column {
                    Column {
                        val startTaskDescription = stringResource(R.string.home_start_task)
                        // Home is an entry point; Chat owns the only editable composer.
                        // Reserve space above the existing input for Senko's head.
                        Box(Modifier.fillMaxWidth().padding(top = if (mascot.enabled) 48.dp else 0.dp)) {
                            Surface(
                                shape = RoundedCornerShape(SenkoRadius.xl), color = MaterialTheme.colorScheme.surfaceContainer,
                                border = androidx.compose.foundation.BorderStroke(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant),
                                modifier = Modifier.fillMaxWidth().graphicsLayer { scaleX = entryScale; scaleY = entryScale }) {
                                Column(Modifier.padding(horizontal = 18.dp).padding(top = 10.dp, bottom = 12.dp)) {
                                    Box(Modifier.fillMaxWidth().heightIn(min = 48.dp)
                                        .clickable(enabled = canStart, interactionSource = entryInteraction, indication = null,
                                            role = androidx.compose.ui.semantics.Role.Button) { start("") }
                                        .semantics { contentDescription = startTaskDescription }, contentAlignment = Alignment.CenterStart) {
                                        Text(if (settingUp && !canStart) stringResource(R.string.home_getting_ready) else stringResource(R.string.home_ask_senko),
                                            style = SenkoType.title, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                                        Spacer(Modifier.weight(1f))
                                        SenkoIconButton(stringResource(R.string.voice_input_picker_title), { start("", voice = true) }, selected = null, enabled = canStart) {
                                            Icon(painterResource(R.drawable.home_mic), null, Modifier.size(SenkoIconSize.large))
                                        }
                                        Surface(onClick = { start("") }, enabled = canStart, interactionSource = entryInteraction,
                                            shape = CircleShape, color = if (canStart) accent else MaterialTheme.colorScheme.surfaceVariant) {
                                            Icon(painterResource(R.drawable.home_arrow), startTaskDescription, Modifier.size(SenkoIconSize.hero).padding(11.5.dp),
                                                tint = if (canStart) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.onSurfaceVariant)
                                        }
                                    }
                                }
                            }

                            if (mascot.enabled) androidx.compose.foundation.Image(
                                painter = mascot.eventImage?.let { androidx.compose.ui.graphics.painter.BitmapPainter(it) }
                                    ?: androidx.compose.ui.res.painterResource(R.drawable.senko_peeking),
                                contentDescription = null,
                                modifier = Modifier.align(Alignment.TopEnd)
                                    .padding(end = 20.dp)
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
                    Box(Modifier.padding(top = 10.dp, bottom = 11.dp)) {
                        Box {
                            val largeText = androidx.compose.ui.platform.LocalDensity.current.fontScale >= 1.5f
                            val columns = if (largeText) 1 else 3
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                listOf(0, 1, 3, 4, 5, 6).chunked(columns).forEach { entries ->
                                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                        entries.forEach { entry ->
                                            when (entry) {
                                                0 -> HomeToolEntry(R.string.home_camera_title, R.string.home_camera_subtitle, R.drawable.home_camera, Modifier.weight(1f)) { showCamera = true }
                                                1 -> HomeToolEntry(R.string.home_browser_title, R.string.home_browser_subtitle, R.drawable.home_browser, Modifier.weight(1f)) { browserPool.ensureTabForUI(); showBrowser = true }
                                                3 -> HomeToolEntry(R.string.home_files_title, R.string.home_files_subtitle, R.drawable.home_files, Modifier.weight(1f), onClick = onFilesClick)
                                                4 -> HomeToolEntry(R.string.home_voice_title, R.string.home_voice_subtitle, R.drawable.home_mic, Modifier.weight(1f)) { com.usesenko.app.ui.voice.VoiceSession.open = true }
                                                5 -> HomeToolEntry(R.string.home_office_title, R.string.home_office_subtitle, R.drawable.home_doc, Modifier.weight(1f)) { showOffice = true }
                                                6 -> HomeToolEntry(R.string.home_production_title, if (com.usesenko.app.code.core.CodeFeature.isEnabled) R.string.home_production_code_subtitle else R.string.home_production_subtitle, R.drawable.home_video, Modifier.weight(1f)) { showProduction = true }
                                            }
                                        }
                                        repeat(columns - entries.size) { Spacer(Modifier.weight(1f)) }
                                    }
                                }
                            }
                        }
                    }
                    if (homeArtifacts.items.isNotEmpty()) {
                        com.usesenko.app.ui.preview.HomeArtifacts(homeArtifacts)
                    }
                    com.usesenko.app.publish.HomePublishedApps(onViewAll = onPublishedAppsClick, notes = publishedNotes)
                    Box(Modifier.padding(top = 10.dp)) {
                        val suggestionPrefs = remember { context.getSharedPreferences("suggestions", android.content.Context.MODE_PRIVATE) }
                        SenkoTaskShortcuts(canStart, start = { start(it) }, onUse = { task ->
                            com.usesenko.app.suggestions.TaskUseLog(suggestionPrefs).record(task.id)
                        })
                    }
                }
                Column(Modifier.padding(top = 25.dp)) {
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
private fun HistoryGrip(expanded: Boolean, collapsedHeight: androidx.compose.ui.unit.Dp, lineHeight: androidx.compose.ui.unit.TextUnit, onToggle: () -> Unit) {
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
        if (!expanded) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            Icon(painterResource(R.drawable.home_history), null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(stringResource(R.string.history), style = SenkoType.body.copy(lineHeight = lineHeight),
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun HomeToolEntry(title: Int, subtitle: Int, icon: Int, modifier: Modifier, onClick: () -> Unit) {
    val hint = stringResource(subtitle)
    Surface(onClick = onClick, modifier = modifier.semantics { contentDescription = hint },
        shape = RoundedCornerShape(SenkoRadius.lg), color = MaterialTheme.colorScheme.surfaceContainer,
        border = androidx.compose.foundation.BorderStroke(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant)) {
        Column(Modifier.fillMaxWidth().heightIn(min = 88.dp).padding(horizontal = 8.dp, vertical = 16.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterVertically)) {
            // Grows with the font scale (up to 2×), so large labels don't sit under a tiny icon.
            val scale = androidx.compose.ui.platform.LocalDensity.current.fontScale.coerceIn(1f, 2f)
            Icon(painterResource(icon), null, Modifier.size(SenkoIconSize.large * scale), tint = MaterialTheme.colorScheme.onSurface)
            Text(stringResource(title), style = SenkoType.emphasis(SenkoType.body),
                textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        }
    }
}
