package com.usesenko.app.ui.browser

import android.content.Intent
import android.view.ViewGroup
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material3.Surface
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.outlined.Cancel
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Menu
import androidx.compose.material.icons.outlined.NorthWest
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Remove
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.browser.BrowserBookmark
import com.usesenko.app.browser.BrowserBookmarkStore
import com.usesenko.app.browser.BrowserHistoryStore
import com.usesenko.app.browser.BrowserTabPool
import com.usesenko.app.browser.UserAgentProfile
import com.usesenko.app.ui.direction.mirrorInRtl
import com.usesenko.app.ui.direction.startsOnRight
import com.usesenko.app.browser.ask.BrowserAskModel
import com.usesenko.app.browser.ask.BrowserEditorHost
import com.usesenko.app.ui.editor.panel.AskSenkoWorkingRing
import com.usesenko.app.ui.editor.panel.EditorChatPanelPlacement
import com.usesenko.app.ui.editor.panel.askSenkoWorking
import com.usesenko.app.ui.editor.panel.askSenkoWorkingState
import com.usesenko.app.ui.editor.panel.rememberVerticalHinge
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.absolutePadding
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.runtime.key
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import com.usesenko.app.ui.direction.withContentDirection
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoProgressBar
import com.usesenko.app.ui.components.SenkoRollingCount
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.LocalSenkoPalette
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoType

/**
 * Browser presentation owns its transient controls; the supplied pool owns all tabs. Ask Senko's button and panel
 * (spec 2026-11-25 §4.5) talk to [askTarget]'s chat: the Home browser's Browser chat, or the chat that opened this
 * browser; null (no Ask Senko) where the browser only watches a run. [openAsk] opens the panel as the browser shows (the
 * chat list's Browser row). [onShowChats] is the menu's "Chats" (the Home browser). The agent overlay stays under the
 * panel, whose Stop ends the turn.
 */
@Composable
fun BrowserSheet(
    tabPool: BrowserTabPool,
    onDismiss: () -> Unit,
    askTarget: BrowserAskModel.Target? = null,
    onShowChats: (() -> Unit)? = null,
    openAsk: Boolean = false,
) {
    val context = LocalContext.current
    val tabs by tabPool.tabs.collectAsState()
    val selectedId by tabPool.selectedTabId.collectAsState()
    val downloads by tabPool.downloads.collectAsState()
    val activeDownload by tabPool.activeDownload.collectAsState()
    val profile by tabPool.currentUserAgentProfile.collectAsState()
    val history = remember(context) { BrowserHistoryStore.getInstance(context) }
    val bookmarkStore = remember(context) { BrowserBookmarkStore.getInstance(context) }
    val bookmarks by bookmarkStore.bookmarks.collectAsState()
    val scope = rememberCoroutineScope()
    var sheet by remember { mutableStateOf<String?>(null) }
    var fire by remember { mutableStateOf(false) }
    var finding by remember(selectedId) { mutableStateOf(false) }
    var zooming by remember(selectedId) { mutableStateOf(false) }
    var editing by remember { mutableStateOf(false) }
    var address by remember { mutableStateOf(TextFieldValue()) }
    var busy by remember { mutableStateOf(tabPool.isAgentBusy) }
    // Senko's find text (the host's find action) opens the find bar with it; its zoom shows in the zoom bar.
    var findText by remember { mutableStateOf("") }
    var zoomGeneration by remember { mutableIntStateOf(0) }
    val selected = tabs.firstOrNull { it.id == selectedId }
    val manager = selected?.manager
    val emptyText = remember { kotlinx.coroutines.flow.MutableStateFlow("") }
    val idleFlag = remember { kotlinx.coroutines.flow.MutableStateFlow(false) }
    val url by (manager?.currentURL ?: emptyText).collectAsState()
    val title by (manager?.pageTitle ?: emptyText).collectAsState()
    val loading by (manager?.isLoading ?: idleFlag).collectAsState()
    val back by (manager?.canGoBack ?: idleFlag).collectAsState()
    val forward by (manager?.canGoForward ?: idleFlag).collectAsState()
    val hasPage = url.isNotBlank() && url != "about:blank"
    val host = BrowserInputResolver.displayHost(url)
    // Held here, not by the panel, so it outlives a moment with no tab; the browser closing takes the panel with it.
    val askScope = rememberCoroutineScope()
    val hostUi = remember(tabPool) {
        BrowserSheetHostUi(tabPool, onFind = { text -> findText = text; editing = false; zooming = false; finding = true }, onZoom = { zoomGeneration++ })
    }
    val canAsk = remember(context) { browserAskAvailable(context) }
    val ask = remember(tabPool, askTarget, canAsk) {
        if (askTarget == null || !canAsk) null
        else BrowserAskModel(tabPool, askTarget, askScope,
            makeHost = { BrowserEditorHost(tabPool, bookmarkStore, history, hostUi, context) },
            loadVM = browserChatLoader(context),
            // Background stops a minimized run too: the panel's own binding goes when it hides.
            processLifecycle = androidx.lifecycle.ProcessLifecycleOwner.get().lifecycle)
    }
    DisposableEffect(ask) { onDispose { ask?.close() } }
    // Always on the browser's scope, so a recomposition never cancels an open halfway.
    fun showAsk(draft: String? = null) {
        val model = ask ?: return
        askScope.launch { model.open(draft) }
    }
    LaunchedEffect(ask, openAsk) { if (openAsk) showAsk() }
    // The panel's rows follow the front page, its loading, the tab count and the favorites.
    val askHost = ask?.host
    LaunchedEffect(askHost, selectedId, url, loading, tabs.size, bookmarks) {
        val current = askHost ?: return@LaunchedEffect
        delay(250)
        current.refreshSuggestions()
    }
    // While Senko loads a page, the pill shows where it is going (spec §4.5).
    val agentLoading = if (busy && loading) manager?.lastRequestedURL?.takeIf { it.isNotBlank() && it != "about:blank" } else null
    var historyEntries by remember { mutableStateOf(history.getEntries()) }
    LaunchedEffect(tabPool) { tabPool.ensureTabForUI() }
    LaunchedEffect(tabPool, tabs) {
        while (true) { busy = tabPool.isAgentBusy; delay(100) }
    }
    LaunchedEffect(url, title, loading, selectedId, sheet) { historyEntries = history.getEntries() }
    LaunchedEffect(url, editing, agentLoading) {
        if (!editing) address = TextFieldValue(agentLoading?.let(BrowserInputResolver::displayHost) ?: host ?: if (hasPage) url else "")
    }
    BrowserPanelWindow(onDismiss) {
        val focus = LocalFocusManager.current
        val keyboard = LocalSoftwareKeyboardController.current
        fun stopEditing() { editing = false; focus.clearFocus(); keyboard?.hide() }
        fun open(value: String) {
            val resolved = BrowserInputResolver.resolve(value) ?: return
            stopEditing(); sheet = null; finding = false
            // Clearing tabs replaces managers; resolve the current owner when the action runs.
            (tabPool.tabs.value.firstOrNull { it.id == tabPool.selectedTabId.value }?.manager ?: tabPool.ensureTabForUI().manager).loadURL(resolved)
        }
        fun share() {
            val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, url)
            context.startActivity(Intent.createChooser(send, null))
        }
        fun leave() {
            when {
                editing -> stopEditing()
                finding -> { finding = false; keyboard?.hide(); focus.clearFocus() }
                zooming -> zooming = false
                // Back hides the panel, as its Minimize: Senko keeps working.
                ask?.isShowing == true -> ask.minimize()
                back && !busy -> manager?.goBack()
                else -> onDismiss()
            }
        }
        BackHandler { leave() }
        // Where Ask Senko's panel sits (as Docs): the phone's sheet over the page, opening at half, with the page ending at
        // its collapsed top; a side column on the trailing edge of a tablet-sized window, the page narrowed beside it;
        // beyond a vertical hinge, the pane after it in reading order.
        val density = LocalDensity.current
        val configuration = LocalConfiguration.current
        val hinge = rememberVerticalHinge()
        val rtl = LocalLayoutDirection.current.startsOnRight
        val rootView = LocalView.current.rootView
        val placement = EditorChatPanelPlacement.resolve(
            configuration.screenWidthDp.toFloat(), configuration.screenHeightDp.toFloat(), hinge, rootView.width, rtl,
        )
        val askShown = ask?.isShowing == true
        // Minimized while Senko works: the Ask button's ring.
        val askWorking = askSenkoWorking(ask?.isMinimized == true, ask?.session)
        var askCoverPx by remember { mutableIntStateOf(0) }
        val askSheet = askShown && placement == EditorChatPanelPlacement.Sheet
        LaunchedEffect(askSheet) { if (!askSheet) askCoverPx = 0 }
        val beside = when {
            !askShown -> Modifier
            placement is EditorChatPanelPlacement.Side -> Modifier.padding(end = placement.widthDp.dp)
            placement is EditorChatPanelPlacement.BeyondHinge && hinge != null -> {
                val pane = with(density) { (if (rtl) hinge.last + 1 else rootView.width - hinge.first).coerceAtLeast(0).toDp() }
                if (rtl) Modifier.absolutePadding(left = pane) else Modifier.absolutePadding(right = pane)
            }
            else -> Modifier
        }
        val cover = with(density) { askCoverPx.toDp() }
        Box(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize().then(beside).background(MaterialTheme.colorScheme.surface)
            .statusBarsPadding().padding(bottom = cover).consumeWindowInsets(PaddingValues(bottom = cover))
            .navigationBarsPadding().imePadding()) {
            if (finding && manager != null) {
                BrowserPanelFind(manager.webView, initial = findText, onDone = { finding = false; findText = ""; focus.clearFocus(); keyboard?.hide() })
            } else {
                BrowserPanelAddress(
                    value = address, editing = editing, enabled = !busy, hasPage = hasPage,
                    loading = loading, secure = url.startsWith("https:"), askAvailable = ask != null, askWorking = askWorking,
                    onChange = { address = it }, onEdit = {
                        if (!editing) { editing = true; address = TextFieldValue(if (hasPage) url else "", TextRange(0, if (hasPage) url.length else 0)) }
                    }, onSubmit = { open(address.text) }, onCancel = ::stopEditing,
                    onClose = onDismiss, onReload = { if (loading) manager?.stopLoading() else manager?.reload() },
                    // Opens the panel over (or beside) the page; the browser stays. Enabled while Senko works, so Stop is in reach.
                    onShare = ::share, onAsk = { stopEditing(); showAsk() },
                )
            }
            // The page-loading strip: 2 dp under the address or find bar, its space kept while idle.
            Box(Modifier.fillMaxWidth().height(2.dp)) {
                if (loading) SenkoProgressBar(Modifier.fillMaxSize())
            }
            Box(Modifier.weight(1f).fillMaxWidth()) {
                if (manager != null && hasPage) BrowserWebView(manager.webView, Modifier.fillMaxSize(), onTouchDown = { selected?.activity?.personTouched(); if (editing) stopEditing() })
                else BrowserStartPage(historyEntries, bookmarks, ::open, Modifier.fillMaxSize())
                if (editing && address.text.isNotBlank() && address.text != url) BrowserSuggestionsList(
                    query = address.text, historyStore = history, showAsk = ask != null,
                    onOpen = ::open, onFill = { address = TextFieldValue(it, TextRange(it.length)) },
                    // The query goes in the panel's composer, unsent.
                    onAsk = { query -> stopEditing(); showAsk(query) },
                )
                if (busy) BrowserPanelBusy {
                    tabs.forEach { it.inUseGraceJob?.cancel(); it.inUseGraceJob = null; it.inUse = false }
                    busy = false
                }
            }
            if (zooming && manager != null) key(zoomGeneration) { BrowserPanelZoom(manager.webView) { zooming = false } }
            if (activeDownload != null) BrowserPanelTransfer(requireNotNull(activeDownload))
            HorizontalDivider()
            Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer)
                .padding(horizontal = 4.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
                BrowserPanelTool(Icons.AutoMirrored.Outlined.ArrowBack, R.string.browser_nav_back, Modifier.weight(1f), back && !busy) { manager?.goBack() }
                BrowserPanelTool(Icons.AutoMirrored.Outlined.ArrowForward, R.string.browser_nav_forward, Modifier.weight(1f), forward && !busy) { manager?.goForward() }
                Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                    // The open-tabs count in a square, drawn at the neighbours' 18 dp glyph size.
                    SenkoIconButton(context.getString(R.string.browser_open_tabs, tabs.size), { sheet = "tabs" }, selected = null,
                        enabled = !busy, modifier = Modifier.testTag("browser.tabs")) {
                        // Clipped so a digit on its way out is not drawn outside the square.
                        Box(Modifier.sizeIn(minWidth = SenkoIconSize.control, minHeight = SenkoIconSize.control).clipToBounds()
                            .border(SenkoBorder.strong, LocalContentColor.current, RoundedCornerShape(SenkoRadius.xs)), contentAlignment = Alignment.Center) {
                            SenkoRollingCount(tabs.size, style = SenkoType.emphasis(SenkoType.micro), color = LocalContentColor.current,
                                contentAlignment = Alignment.Center)
                        }
                    }
                }
                Box(Modifier.weight(1f)) {
                    BrowserPanelTool(Icons.Outlined.Menu, R.string.browser_menu, Modifier.fillMaxWidth().testTag("browser.menu")) { sheet = "menu" }
                }
            }
        }
            // Over the page and its agent overlay, so the panel's Stop stays in reach while Senko works.
            if (ask != null && askShown) BrowserAskPanelView(ask, hinge) { top ->
                if (askSheet) askCoverPx = (rootView.height - top.toInt()).coerceAtLeast(0)
            }
        }
        when (sheet) {
            "menu" -> BrowserMenuSheet(
                title = title.takeIf { hasPage && it.isNotBlank() }, host = host, hasPage = hasPage,
                isBookmarked = bookmarkStore.contains(url), isDesktop = profile == UserAgentProfile.DESKTOP_CHROME,
                canAddTab = !busy && tabs.size < BrowserTabPool.MAX_TABS, downloadCount = downloads.size,
                onNewTab = { scope.launch { tabPool.newTabFromUI(); stopEditing() } },
                onAskSenko = if (ask != null) ({ showAsk() }) else null,
                onChats = onShowChats,
                onSettings = { sheet = "settings" },
                onToggleBookmark = { if (bookmarkStore.contains(url)) bookmarkStore.remove(url) else bookmarkStore.add(url, title) },
                onShare = ::share, onFind = { stopEditing(); zooming = false; finding = true }, onZoom = { stopEditing(); finding = false; zooming = true },
                onToggleDesktop = { tabPool.setUserAgentFromUI(if (profile == UserAgentProfile.DESKTOP_CHROME) UserAgentProfile.MOBILE_CHROME else UserAgentProfile.DESKTOP_CHROME) },
                onBookmarks = { sheet = "bookmarks" }, onHistory = { sheet = "history" }, onDownloads = { sheet = "downloads" }, onDismiss = { sheet = null },
                canClearData = !busy, onClearData = { fire = true },
            )
            "tabs" -> BrowserTabsSheet(tabPool, selectedId) { sheet = null }
            "settings" -> BrowserSettingsSheet(tabPool) { sheet = null }
            "history" -> BrowserHistorySheet(history, ::open) { sheet = null }
            "downloads" -> BrowserDownloadsSheet(tabPool) { sheet = null }
            "bookmarks" -> BrowserBookmarksSheet(bookmarks, ::open, { bookmarkStore.remove(it.url) }) { sheet = null }
        }
        if (fire) SenkoDialog(
            title = stringResource(R.string.browser_fire_title),
            text = stringResource(R.string.browser_fire_message),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.cancel), Icons.Outlined.Close) { fire = false },
                SenkoDialogAction(stringResource(R.string.browser_settings_clear), Icons.Outlined.Delete, SenkoActionKind.Destructive) {
                    fire = false; stopEditing(); finding = false; zooming = false
                    scope.launch {
                        tabPool.resetTabsFromUI()
                        history.clear(); historyEntries = emptyList()
                        android.webkit.CookieManager.getInstance().removeAllCookies(null)
                        android.webkit.CookieManager.getInstance().flush()
                        android.webkit.WebStorage.getInstance().deleteAllData()
                        com.usesenko.app.ui.preview.PageProfiles.deleteAll()
                        tabPool.ensureTabForUI()
                    }
                },
            ),
            onDismiss = { fire = false },
        )
    }
}

@Composable
private fun BrowserPanelWindow(onDismiss: () -> Unit, content: @Composable () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(
        dismissOnBackPress = false, dismissOnClickOutside = false,
        usePlatformDefaultWidth = false, decorFitsSystemWindows = false,
    )) {
        val view = LocalView.current
        SideEffect {
            val window = (view.parent as? DialogWindowProvider)?.window
            if (window != null) {
                window.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
                window.addFlags(WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS)
                window.statusBarColor = colors.surface.toArgb()
                window.navigationBarColor = colors.surface.toArgb()
                window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
                WindowCompat.setDecorFitsSystemWindows(window, false)
                WindowCompat.getInsetsController(window, view).apply {
                    isAppearanceLightStatusBars = colors.surface.luminance() > 0.5f
                    isAppearanceLightNavigationBars = colors.surface.luminance() > 0.5f
                }
            }
        }
        Surface(Modifier.fillMaxSize(), color = colors.surface, content = content)
    }
}

@Composable
private fun BrowserPanelAddress(
    value: TextFieldValue, editing: Boolean, enabled: Boolean, hasPage: Boolean,
    loading: Boolean, secure: Boolean, askAvailable: Boolean, askWorking: Boolean,
    onChange: (TextFieldValue) -> Unit, onEdit: () -> Unit, onSubmit: () -> Unit,
    onCancel: () -> Unit, onClose: () -> Unit, onReload: () -> Unit, onShare: () -> Unit,
    onAsk: () -> Unit,
) {
    val requester = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    val contextClose = stringResource(R.string.browser_close)
    val description = stringResource(R.string.browser_address_placeholder)
    LaunchedEffect(editing) { if (editing) { requester.requestFocus(); keyboard?.show() } }
    Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        if (!editing) com.usesenko.app.ui.components.SenkoCloseButton(onClick = onClose, description = contextClose)
        Row(Modifier.weight(1f).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainer)
            .padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (editing) BrowserPanelTool(Icons.Outlined.Close, R.string.cancel, onClick = onCancel)
            else Box(Modifier.padding(horizontal = 8.dp).size(SenkoIconSize.large), contentAlignment = Alignment.Center) {
                if (loading) SenkoSpinner()
                else Icon(if (!hasPage) Icons.Outlined.Search else if (secure) Icons.Outlined.Lock else Icons.Outlined.Language,
                    null, Modifier.size(SenkoIconSize.large), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            BasicTextField(value = value, onValueChange = { if (editing) onChange(it) }, singleLine = true, enabled = enabled, readOnly = !editing,
                // Address or search: a URL reads left-to-right, an Arabic query right-to-left, by its own first letter.
                textStyle = SenkoType.headlinePlain.copy(color = MaterialTheme.colorScheme.onSurface).withContentDirection(),
                cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go),
                keyboardActions = KeyboardActions(onGo = { onSubmit() }),
                modifier = Modifier.weight(1f).focusRequester(requester).onPreviewKeyEvent { event ->
                    if (!editing || event.type != KeyEventType.KeyDown) false
                    else when (event.key) {
                        Key.Escape -> { onCancel(); true }
                        Key.Enter -> { onSubmit(); true }
                        else -> false
                    }
                }.onFocusChanged { if (it.isFocused) onEdit() }
                    .testTag("browser.address").semantics { contentDescription = description },
                decorationBox = { field -> Box { if (value.text.isEmpty()) Text(description, style = SenkoType.headlinePlain, color = MaterialTheme.colorScheme.onSurfaceVariant); field() } },
            )
            if (editing && value.text.isNotEmpty()) BrowserPanelTool(Icons.Outlined.Cancel, R.string.browser_clear_address, enabled = enabled) { onChange(TextFieldValue()) }
            if (!editing && hasPage) {
                BrowserPanelTool(if (loading) Icons.Outlined.Close else Icons.Outlined.Refresh, if (loading) R.string.browser_stop else R.string.browser_reload, enabled = enabled, onClick = onReload)
                BrowserPanelTool(Icons.Outlined.Share, R.string.browser_share, enabled = enabled, onClick = onShare)
                Box(Modifier.width(1.dp).height(24.dp).background(MaterialTheme.colorScheme.outlineVariant))
            }
            if (askAvailable) {
                // Opens Ask Senko's panel; it stays enabled while Senko works, so the panel's Stop is in reach.
                // While Senko works with the panel minimized, a ring turns around it.
                Box(Modifier.size(48.dp).clip(CircleShape)
                    .clickable(role = Role.Button, onClick = onAsk)
                    .askSenkoWorkingState(askWorking)
                    .testTag("browser.askSenko"), contentAlignment = Alignment.Center) {
                    AskSenkoWorkingRing(askWorking) { AskSenkoIcon(stringResource(R.string.browser_ask_senko)) }
                }
            } else Spacer(Modifier.width(8.dp))
        }
    }
}

/** A bar or field glyph: a [SenkoIconButton] whose target is the whole space [modifier] gives it (a weighted toolbar slot). */
@Composable
private fun BrowserPanelTool(icon: ImageVector, description: Int, modifier: Modifier = Modifier,
    enabled: Boolean = true, onClick: () -> Unit) {
    SenkoIconButton(icon, stringResource(description), onClick, selected = null, enabled = enabled,
        modifier = modifier, fillSlot = true)
}

/** Ask Senko's glyph: the ember Senko mark (not sparkles; docs/design/senko-interface.md). */
@Composable
internal fun AskSenkoIcon(contentDescription: String?, tint: Color = MaterialTheme.colorScheme.primary) {
    Icon(painterResource(R.drawable.senko_mark), contentDescription, Modifier.size(SenkoIconSize.large), tint = tint)
}

@Composable
private fun BrowserPanelFind(view: android.webkit.WebView, initial: String = "", onDone: () -> Unit) {
    var query by remember(view, initial) { mutableStateOf(initial) }
    var count by remember(view) { mutableIntStateOf(0) }
    var active by remember(view) { mutableIntStateOf(0) }
    val focus = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    DisposableEffect(view) {
        view.setFindListener { index, total, finished -> if (finished) { active = index; count = total } }
        onDispose { view.setFindListener(null); view.clearMatches() }
    }
    LaunchedEffect(query, view) { if (query.isEmpty()) { view.clearMatches(); count = 0 } else view.findAllAsync(query) }
    LaunchedEffect(view) { focus.requestFocus(); keyboard?.show() }
    val label = stringResource(R.string.browser_find_in_page)
    Row(Modifier.fillMaxWidth().padding(start = 12.dp, end = 4.dp, top = 8.dp, bottom = 8.dp).clip(CircleShape)
        .background(MaterialTheme.colorScheme.surfaceContainer).padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Outlined.Search, null, Modifier.padding(horizontal = 8.dp).size(SenkoIconSize.large), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        BasicTextField(query, { query = it }, singleLine = true,
            modifier = Modifier.weight(1f).focusRequester(focus).semantics { contentDescription = label }
                .onPreviewKeyEvent { event ->
                    if (event.type == KeyEventType.KeyDown && event.key == Key.Enter) {
                        if (count > 0) view.findNext(true)
                        true
                    } else false
                },
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
            keyboardActions = KeyboardActions(onSearch = { if (count > 0) view.findNext(true) }),
            textStyle = SenkoType.headlinePlain.copy(color = MaterialTheme.colorScheme.onSurface),
            cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
            decorationBox = { field -> Box { if (query.isEmpty()) Text(label, style = SenkoType.headlinePlain, color = MaterialTheme.colorScheme.onSurfaceVariant); field() } },
        )
        if (query.isNotEmpty()) Text(if (count == 0) stringResource(R.string.browser_find_no_matches) else stringResource(R.string.browser_find_count, active + 1, count), style = SenkoType.caption, color = MaterialTheme.colorScheme.onSurfaceVariant)
        BrowserPanelTool(Icons.Outlined.KeyboardArrowUp, R.string.browser_find_previous, enabled = count > 0) { view.findNext(false) }
        BrowserPanelTool(Icons.Outlined.KeyboardArrowDown, R.string.browser_find_next, enabled = count > 0) { view.findNext(true) }
        BrowserPanelTool(Icons.Outlined.Close, R.string.browser_find_done, onClick = onDone)
    }
}

@Composable
private fun BrowserPanelZoom(view: android.webkit.WebView, onDone: () -> Unit) {
    var zoom by remember(view) { mutableIntStateOf(view.settings.textZoom) }
    fun change(value: Int) { zoom = value.coerceIn(50, 300); view.settings.textZoom = zoom }
    Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer).padding(horizontal = 12.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.browser_zoom), style = MaterialTheme.typography.labelLarge, modifier = Modifier.padding(start = 4.dp))
        Spacer(Modifier.weight(1f))
        BrowserPanelTool(Icons.Outlined.Remove, R.string.browser_zoom_out, enabled = zoom > 50) { change(zoom - 10) }
        // The current zoom; a tap resets it to 100 %.
        SenkoChip("$zoom%", null, selected = null, onClick = { change(100) }, value = true,
            modifier = Modifier.semantics { contentDescription = "$zoom%" })
        BrowserPanelTool(Icons.Outlined.Add, R.string.browser_zoom_in, enabled = zoom < 300) { change(zoom + 10) }
        BrowserPanelTool(Icons.Outlined.Close, R.string.browser_find_done, onClick = onDone)
    }
}

@Composable
private fun BrowserPanelTransfer(transfer: BrowserTabPool.DownloadUiState) {
    Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer).padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons.Outlined.Download, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.primary)
        Text(transfer.filename, style = SenkoType.caption, maxLines = 1, overflow = TextOverflow.Ellipsis)
        // The strip keeps its earlier 3 dp bar: a shorter height given here sets the bar's thickness.
        if (transfer.progress < 0f) {
            SenkoProgressBar(Modifier.weight(1f).height(3.dp))
        } else {
            SenkoProgressBar(progress = { transfer.progress }, modifier = Modifier.weight(1f).height(3.dp))
        }
    }
}

@Composable
private fun BrowserPanelBusy(onTakeover: () -> Unit) {
    val palette = LocalSenkoPalette.current
    // The page dims under the pill at its earlier 38 %, a lighter shade of the overlay black.
    Box(Modifier.fillMaxSize().background(palette.overlay.copy(alpha = 0.38f)).clickable(enabled = false) {}, contentAlignment = Alignment.Center) {
        Row(Modifier.clip(CircleShape).background(palette.overlay).padding(horizontal = 20.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            // Reduced motion: a steady dot.
            val pulse = if (com.usesenko.app.ui.theme.LocalReduceMotion.current) null else rememberInfiniteTransition(label = "browser activity")
                .animateFloat(0.4f, 1f, com.usesenko.app.ui.theme.SenkoMotion.pulseLoop(), label = "activity dot")
            Box(Modifier.size(8.dp).graphicsLayer { alpha = pulse?.value ?: 1f }.background(MaterialTheme.colorScheme.primary, CircleShape))
            Text(stringResource(R.string.browser_senko_browsing), color = palette.onOverlay.copy(alpha = 0.9f), style = SenkoType.emphasis(SenkoType.footnote))
            Box(Modifier.width(1.dp).height(16.dp).background(palette.onOverlay.copy(alpha = 0.3f)))
            Text(stringResource(R.string.browser_takeover), color = MaterialTheme.colorScheme.primary, style = SenkoType.emphasis(SenkoType.footnote),
                modifier = Modifier.clickable(onClick = onTakeover))
        }
    }
}

@Composable
private fun SuggestionRow(icon: ImageVector, text: String, onClick: () -> Unit, onFill: (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).heightIn(min = 56.dp).padding(start = 16.dp, end = if (onFill == null) 16.dp else 4.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Icon(icon, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(text, style = SenkoType.headline, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
        // Points up toward the field's start edge, so it mirrors with the field (no AutoMirrored NorthWest exists).
        if (onFill != null) SenkoIconButton(Icons.Outlined.NorthWest, stringResource(R.string.browser_edit_search), onFill,
            selected = null, modifier = Modifier.mirrorInRtl())
    }
}

private fun startPageDomain(host: String): String = host.removePrefix("www.")

@Composable
private fun BrowserSuggestionsList(
    query: String,
    historyStore: BrowserHistoryStore,
    showAsk: Boolean,
    onOpen: (String) -> Unit,
    onFill: (String) -> Unit,
    onAsk: (String) -> Unit,
) {
    val trimmed = query.trim()
    var suggestions by remember { mutableStateOf(emptyList<String>()) }
    LaunchedEffect(trimmed) {
        if (trimmed.isEmpty()) { suggestions = emptyList(); return@LaunchedEffect }
        delay(200)
        suggestions = BrowserSuggestions.fetch(trimmed)
    }
    val site = remember(trimmed) {
        if (BrowserInputResolver.looksLikeHost(trimmed)) trimmed
        else historyStore.uniqueDomains().map { it.removePrefix("www.") }.distinct()
            .firstOrNull { it.startsWith(trimmed.lowercase()) && trimmed.length >= 2 }
    }
    // Google often echoes the typed host back; the site row already covers it.
    val searchSuggestions = suggestions.filterNot { it.equals(site, ignoreCase = true) }
    val cardShape = RoundedCornerShape(SenkoRadius.xl)
    val cardBg = MaterialTheme.colorScheme.surfaceContainer
    LazyColumn(
        modifier = Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface),
        contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (site != null) {
            item(key = "site") {
                Column(Modifier.fillMaxWidth().clip(cardShape).background(cardBg)) {
                    SuggestionRow(Icons.Outlined.Language, site, onClick = { BrowserInputResolver.resolve(site)?.let(onOpen) })
                }
            }
        }
        if (searchSuggestions.isNotEmpty()) {
            item(key = "search") {
                Column(Modifier.fillMaxWidth().clip(cardShape).background(cardBg)) {
                    searchSuggestions.forEachIndexed { index, suggestion ->
                        SuggestionRow(
                            Icons.Outlined.Search, suggestion,
                            // A host-shaped suggestion ("example.com") opens the site, like typing it.
                            onClick = { BrowserInputResolver.resolve(suggestion)?.let(onOpen) },
                            onFill = { onFill(suggestion) },
                        )
                        if (index < searchSuggestions.lastIndex) HorizontalDivider(Modifier.padding(start = 56.dp))
                    }
                }
            }
        }
        if (showAsk) {
            item(key = "ask") {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .clip(cardShape)
                        .background(cardBg)
                        .clickable { onAsk(trimmed) }
                        .heightIn(min = 64.dp)
                        .padding(horizontal = 16.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    AskSenkoIcon(contentDescription = null)
                    Column(Modifier.weight(1f)) {
                        Text(trimmed, style = MaterialTheme.typography.bodyLarge, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Text(stringResource(R.string.browser_ask_senko), style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
    }
}

@Composable
private fun BrowserStartPage(
    entries: List<BrowserHistoryStore.Entry>,
    favorites: List<BrowserBookmark>,
    onOpen: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val frequent = remember(entries) {
        val latest = LinkedHashMap<String, String>()
        val counts = HashMap<String, Int>()
        for (entry in entries) {
            val domain = startPageDomain(entry.domain)
            if (domain.isEmpty()) continue
            counts[domain] = (counts[domain] ?: 0) + 1
            if (domain !in latest) {
                val scheme = runCatching { java.net.URI(entry.url).scheme }.getOrNull() ?: "https"
                latest[domain] = "$scheme://${entry.domain}"
            }
        }
        counts.entries
            .sortedWith(compareByDescending<Map.Entry<String, Int>> { it.value }.thenBy { it.key })
            .take(8)
            .map { it.key to latest.getValue(it.key) }
    }
    val favoriteSites = remember(favorites) {
        favorites.take(8).map { (BrowserInputResolver.displayHost(it.url) ?: it.url) to it.url }
    }
    val hasTiles = frequent.isNotEmpty() || favoriteSites.isNotEmpty()

    Column(
        modifier = modifier
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp, vertical = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = if (hasTiles) Arrangement.spacedBy(28.dp) else Arrangement.Center,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            modifier = Modifier.padding(top = if (hasTiles) 32.dp else 0.dp)
                .then(if (hasTiles) Modifier else Modifier.padding(bottom = 64.dp)),
        ) {
            Icon(painterResource(R.drawable.senko_mark), contentDescription = null,
                // style: exception (Brand marks and mascot: the large Senko mark on the empty browser page, its drawn size)
                tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(96.dp))
            // style: exception (Brand marks and mascot: the "senko" wordmark under the mark, its drawn size, weight and tracking)
            Text("senko", fontSize = 34.sp, fontWeight = FontWeight.Bold, letterSpacing = (-1).sp,
                modifier = Modifier.padding(top = 8.dp))
            if (!hasTiles) Text(stringResource(R.string.browser_start_hint), Modifier.padding(top = 16.dp).widthIn(max = 300.dp),
                style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        }
        if (favoriteSites.isNotEmpty()) {
            SiteGrid(stringResource(R.string.browser_favorites), favoriteSites, onOpen)
        }
        if (frequent.isNotEmpty()) {
            SiteGrid(stringResource(R.string.browser_frequently_visited), frequent, onOpen)
        }
    }
}

@Composable
private fun SiteGrid(title: String, sites: List<Pair<String, String>>, onOpen: (String) -> Unit) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
        sites.chunked(4).forEach { row ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                row.forEach { (domain, url) ->
                    Column(
                        modifier = Modifier
                            .weight(1f)
                            .clip(RoundedCornerShape(SenkoRadius.md))
                            .clickable { onOpen(url) }
                            .padding(vertical = 4.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        SiteTile(domain, size = 56.dp)
                        Text(domain, style = MaterialTheme.typography.labelSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
                repeat(4 - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

@Composable
internal fun SiteTile(domain: String, size: Dp) {
    val hues = floatArrayOf(7f, 29f, 47f, 119f, 162f, 198f, 223f, 259f, 299f, 331f)
    // style: exception (Document and canvas content: the site's letter tile stands in for its favicon, coloured from the site's domain)
    val tint = Color.hsv(hues[Math.floorMod(domain.hashCode(), hues.size)], 0.55f, 0.78f)
    Box(
        // style: exception (Document and canvas content: the site's letter tile, shaped like an app icon at any size)
        modifier = Modifier.size(size).clip(RoundedCornerShape(size * 0.22f)).background(tint),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            domain.firstOrNull()?.uppercaseChar()?.toString() ?: "?",
            // style: exception (Document and canvas content: the site's letter on its own tile colour, white in both appearances)
            color = Color.White,
            fontWeight = FontWeight.SemiBold,
            // style: exception (Document and canvas content: the site's letter, sized with its tile as an app icon's is)
            fontSize = (size.value * 0.42f).sp,
        )
    }
}
