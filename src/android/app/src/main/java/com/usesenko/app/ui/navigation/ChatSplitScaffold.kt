package com.usesenko.app.ui.navigation

import android.content.SharedPreferences
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.VerticalDivider
import androidx.compose.material3.adaptive.ExperimentalMaterial3AdaptiveApi
import androidx.compose.material3.adaptive.currentWindowAdaptiveInfo
import androidx.compose.material3.adaptive.currentWindowSize
import androidx.compose.material3.adaptive.layout.AnimatedPane
import androidx.compose.material3.adaptive.layout.ListDetailPaneScaffoldRole
import androidx.compose.material3.adaptive.layout.ThreePaneScaffoldDestinationItem
import androidx.compose.material3.adaptive.layout.ThreePaneScaffoldPaneScope
import androidx.compose.material3.adaptive.layout.calculatePaneScaffoldDirective
import androidx.compose.material3.adaptive.navigation.NavigableListDetailPaneScaffold
import androidx.compose.material3.adaptive.navigation.rememberListDetailPaneScaffoldNavigator
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.SaveableStateHolder
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.key.*
import androidx.compose.ui.input.pointer.PointerIcon
import androidx.compose.ui.input.pointer.pointerHoverIcon
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.window.core.layout.WindowSizeClass
import com.usesenko.app.share.ShareCoordinator
import com.usesenko.app.ui.chat.ChatViewModelStore
import kotlinx.coroutines.launch
import com.usesenko.app.ui.direction.startsOnRight

/** The detail pane id that shows Home instead of a chat. */
internal const val HOME_PANE_ID = "__home__"

@OptIn(ExperimentalMaterial3AdaptiveApi::class)
@Composable
internal fun chatUsesTwoPanes(): Boolean = currentWindowAdaptiveInfo().windowSizeClass.let {
    it.isWidthAtLeastBreakpoint(700) && it.isHeightAtLeastBreakpoint(480)
}

/** Sidebar width and collapse, written back to the pane preferences only when they settle. */
@Stable
private class SidebarState(
    private val windowWidth: Float,
    private val preferences: SharedPreferences,
    width: MutableFloatState,
    collapsed: MutableState<Boolean>,
) {
    var width by width
        private set
    var collapsed by collapsed
        private set

    fun dragBy(deltaDp: Float) { width = ChatPanePolicy.width(windowWidth, width + deltaDp) }
    fun saveWidth() { preferences.edit().putFloat(ChatPanePolicy.widthKey, width).apply() }
    fun toggle() {
        collapsed = !collapsed
        preferences.edit().putBoolean(ChatPanePolicy.collapsedKey, collapsed).apply()
    }
}

@Composable
private fun rememberSidebarState(initialSessionId: String?): SidebarState {
    val context = LocalContext.current
    val density = LocalDensity.current
    val windowWidth = with(density) { currentWindowSize().width.toDp().value }
    val preferences = remember(context) { context.getSharedPreferences(ChatPanePolicy.preferences, 0) }
    val width = remember(windowWidth, preferences) {
        mutableFloatStateOf(ChatPanePolicy.width(windowWidth,
            if (preferences.contains(ChatPanePolicy.widthKey)) preferences.getFloat(ChatPanePolicy.widthKey, 0f) else null))
    }
    val collapsed = rememberSaveable {
        // Written here, not in an effect: it runs once per saved state, so a collapse left over
        // from an earlier chat is cleared when nothing is restored.
        val restore = initialSessionId != null && preferences.getBoolean(ChatPanePolicy.collapsedKey, false)
        preferences.edit().putBoolean(ChatPanePolicy.collapsedKey, restore).apply()
        mutableStateOf(restore)
    }
    return remember(windowWidth, preferences, width, collapsed) { SidebarState(windowWidth, preferences, width, collapsed) }
}

@OptIn(ExperimentalMaterial3AdaptiveApi::class)
@Composable
fun ChatSplitScaffold(
    initialSessionId: String?,
    listPane: @Composable (selectedSessionId: String?, draftPlaceholderId: String?, onSessionSelected: (String) -> Unit, onToggleSidebar: (() -> Unit)?) -> Unit,
    detailPane: @Composable (sessionId: String, onBack: () -> Unit, onNewChatInPane: () -> Unit,
        onMoveToInPane: (String) -> Unit, onToggleSidebar: (() -> Unit)?, sidebarCollapsed: Boolean) -> Unit,
) {
    val twoPanes = chatUsesTwoPanes()
    val sidebar = rememberSidebarState(initialSessionId)
    // Handed on as State: only the pane that sizes itself and the handle's placement follow each frame.
    // Not a token: the width also follows the resize handle under a finger, where the default spring (no bounce)
    // retargets every frame without restarting a timed curve.
    val displayedWidth = animateDpAsState(if (sidebar.collapsed) 0.dp else sidebar.width.dp, label = "chat sidebar")
    val base = calculatePaneScaffoldDirective(currentWindowAdaptiveInfo())
    val directive = base.copy(maxHorizontalPartitions = if (twoPanes) base.maxHorizontalPartitions else 1,
        horizontalPartitionSpacerSize = 0.dp, defaultPanePreferredWidth = 380.dp)
    val initialHistory = remember(initialSessionId) {
        listOfNotNull(
            ThreePaneScaffoldDestinationItem<String>(ListDetailPaneScaffoldRole.List, null),
            initialSessionId?.let { ThreePaneScaffoldDestinationItem(ListDetailPaneScaffoldRole.Detail, it) },
        )
    }
    // AndroidX 1.2 updates the directive in place; keep its saveable navigator alive on resize.
    val navigator = rememberListDetailPaneScaffoldNavigator(scaffoldDirective = directive, initialDestinationHistory = initialHistory)
    // In 1.2, a directive change updates scaffoldValue but leaves the transition at
    // its previous value. A zero-progress seek settles at the current destination
    // without popping history or recreating the chat when the window changes.
    LaunchedEffect(directive) { navigator.seekBack(fraction = 0f) }
    val scope = rememberCoroutineScope()
    val select: (String) -> Unit = { id -> scope.launch { navigator.navigateTo(ListDetailPaneScaffoldRole.Detail, id) } }
    val draft: () -> Unit = { select(newDraftSessionId()) }
    val back: () -> Unit = { scope.launch { navigator.navigateBack() } }
    val selected = navigator.currentDestination?.takeIf { it.pane == ListDetailPaneScaffoldRole.Detail }?.contentKey
    val canonical = selected?.let { ChatViewModelStore.rememberPersistedId(it) }
    // A chat route can show Home without leaving the route: Back from a chat opened directly, or
    // Home in the sidebar. The host only routes warm shares from the session list, so with no chat
    // here to drain it the share would wait unseen until it expires. Open a draft to receive it.
    val shareVersion by ShareCoordinator.bufferVersion.collectAsState()
    val showsChat = selected != null && selected != HOME_PANE_ID
    LaunchedEffect(shareVersion) {
        if (initialSessionId != null && !showsChat && ShareCoordinator.hasBufferedShare) draft()
    }
    // A group chat opens in the pane the person's own chats open in.
    com.usesenko.app.ui.peoplechat.PeopleChatPaneRequests(select)
    val historyState = rememberSaveableStateHolder()
    Box(Modifier.fillMaxSize().testTag("chat.split").onPreviewKeyEvent { event ->
        when (ChatPanePolicy.shortcut(event.nativeKeyEvent.keyCode, event.type == KeyEventType.KeyDown, event.isCtrlPressed, event.isMetaPressed)) {
            ChatPanePolicy.Shortcut.Draft -> { draft(); true }
            ChatPanePolicy.Shortcut.Search -> { SessionSearchRequest.focusSearch(); true }
            null -> false
        }
    }) {
        NavigableListDetailPaneScaffold(navigator = navigator,
            listPane = {
                HistoryPane(twoPanes, displayedWidth, historyState) {
                    listPane(if (twoPanes) canonical else null,
                        selected?.takeIf { twoPanes && isDraftSessionId(canonical) }, select,
                        if (twoPanes) sidebar::toggle else null)
                }
            },
            detailPane = {
                ChatPane(showDivider = twoPanes && !sidebar.collapsed) {
                    detailPane(selected ?: HOME_PANE_ID, back, draft, select,
                        if (twoPanes) sidebar::toggle else null, sidebar.collapsed)
                }
            },
        )
        if (twoPanes && !sidebar.collapsed) SidebarResizeHandle(displayedWidth, sidebar)
    }
}

@OptIn(ExperimentalMaterial3AdaptiveApi::class)
@Composable
private fun ThreePaneScaffoldPaneScope.HistoryPane(
    twoPanes: Boolean,
    width: State<Dp>,
    historyState: SaveableStateHolder,
    content: @Composable () -> Unit,
) {
    val displayedWidth = width.value
    val paneWidth = when {
        !twoPanes -> Modifier
        displayedWidth > 0.dp -> Modifier.preferredWidth(displayedWidth)
        else -> Modifier.preferredWidth(0f)
    }
    AnimatedPane(modifier = paneWidth.testTag("chat.list")) {
        historyState.SaveableStateProvider("history", content)
    }
}

@OptIn(ExperimentalMaterial3AdaptiveApi::class)
@Composable
private fun ThreePaneScaffoldPaneScope.ChatPane(showDivider: Boolean, content: @Composable () -> Unit) {
    AnimatedPane(Modifier.testTag("chat.detail")) {
        Row(Modifier.fillMaxSize()) {
            if (showDivider) VerticalDivider(Modifier.width(1.dp), color = MaterialTheme.colorScheme.outlineVariant)
            Box(Modifier.weight(1f)) { content() }
        }
    }
}

@Composable
private fun SidebarResizeHandle(displayedWidth: State<Dp>, sidebar: SidebarState) {
    val context = LocalContext.current
    val density = LocalDensity.current
    // draggable reports physical deltas (DirectionPremisesTest); the sidebar grows toward the reading end.
    val rtl = LocalLayoutDirection.current.startsOnRight
    Box(Modifier.offset { IntOffset((displayedWidth.value - 12.dp).roundToPx(), 0) }.width(24.dp).fillMaxHeight().testTag("chat.divider")
        .pointerHoverIcon(PointerIcon(android.view.PointerIcon.getSystemIcon(context, android.view.PointerIcon.TYPE_HORIZONTAL_DOUBLE_ARROW)))
        .draggable(rememberDraggableState { pixels -> sidebar.dragBy(with(density) { pixels.toDp().value }) },
            Orientation.Horizontal, reverseDirection = rtl, onDragStopped = { sidebar.saveWidth() }))
}
