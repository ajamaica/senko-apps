package com.usesenko.app.ui.peoplechat

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.text
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextOverflow
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import com.usesenko.app.R
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.peoplechat.PeopleChat
import com.usesenko.app.peoplechat.PeopleChatFixture
import com.usesenko.app.peoplechat.PeopleChatLaunch
import com.usesenko.app.peoplechat.PeopleChatRoute
import com.usesenko.app.peoplechat.PeopleChatStore
import com.usesenko.app.ui.sessions.HistoryRowEndSlot
import com.usesenko.app.ui.sessions.HistoryRowMinHeight
import com.usesenko.app.ui.components.SenkoBadge
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.rememberSenkoCountFormat
import com.usesenko.app.ui.direction.ReadsInOwnDirection
import com.usesenko.app.ui.direction.withContentDirection
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace

/**
 * The group chat sheets over the app, mounted once at the root: New and Join. A chat itself opens in the chat pane,
 * as the person's own chats do (see [PeopleChatPaneRequests]). It also keeps the store listening while the app is in
 * front with a Senko session.
 */
@Composable
internal fun PeopleChatHost() {
    val context = LocalContext.current
    val store = remember { PeopleChatStore.get(context) }
    val state by store.state.collectAsState()
    val owner = LocalLifecycleOwner.current
    DisposableEffect(owner) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_START -> if (PeopleChatLaunch.usesFixture || SenkoApiClient.get(context).signedIn) store.start()
                Lifecycle.Event.ON_STOP -> store.stop()
                else -> Unit
            }
        }
        owner.lifecycle.addObserver(observer)
        onDispose { owner.lifecycle.removeObserver(observer) }
    }
    LaunchedEffect(Unit) {
        when (PeopleChatLaunch.takeScreen("new", "join", "chat")) {
            "new" -> store.present(PeopleChatRoute.New)
            "join" -> store.openInvite(PeopleChatFixture.INVITE_CODE)
            "chat" -> store.present(PeopleChatRoute.Chat(PeopleChatFixture.TRIP_ID))
        }
        if (PeopleChatLaunch.screen in setOf("people", "invite", "profile", "senko")) store.present(PeopleChatRoute.Chat(PeopleChatFixture.TRIP_ID))
    }
    when (val route = state.route) {
        PeopleChatRoute.New -> PeopleChatNewSheet(store)
        is PeopleChatRoute.Join -> key(route.code) { PeopleChatJoinSheet(route.code, store) }
        is PeopleChatRoute.Chat, null -> Unit
    }
}

/** A group chat's place in the chat pane: its pane id, beside the ids of the person's own chats. */
internal object PeopleChatPane {
    private const val PREFIX = "__people__"
    fun id(chatId: String): String = PREFIX + chatId
    /** The group chat a pane id names, or null for one of the person's own chats, a draft or Home. */
    fun chatId(paneId: String?): String? = paneId?.takeIf { it.startsWith(PREFIX) }?.removePrefix(PREFIX)?.takeIf { it.isNotEmpty() }
}

/**
 * Opens a requested group chat (History's row, a new chat, a joined one) in the chat pane on screen, through the same
 * [open] a tap on one of the person's own chats uses. A request made while another screen covers the chats waits
 * for the return.
 */
@Composable
internal fun PeopleChatPaneRequests(open: (paneId: String) -> Unit) {
    val context = LocalContext.current
    val store = remember { PeopleChatStore.get(context) }
    val owner = LocalLifecycleOwner.current
    val opens by rememberUpdatedState(open)
    LaunchedEffect(store, owner) {
        owner.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            store.state.map { it.route }.distinctUntilChanged().collect { route ->
                if (route is PeopleChatRoute.Chat) {
                    opens(PeopleChatPane.id(route.id))
                    store.present(null)
                }
            }
        }
    }
}

/**
 * A group chat in the chat pane. When the chat goes (the person left it or was removed), so does the screen.
 */
@Composable
internal fun PeopleChatPaneScreen(
    chatId: String, onBack: () -> Unit, isTwoPane: Boolean, onToggleSidebar: (() -> Unit)?, sidebarCollapsed: Boolean,
) {
    val context = LocalContext.current
    val store = remember { PeopleChatStore.get(context) }
    val state by store.state.collectAsState()
    val here = state.chat(chatId) != null
    var known by rememberSaveable(chatId) { mutableStateOf(false) }
    LaunchedEffect(here) {
        if (here) known = true else if (known) onBack()
    }
    PeopleChatScreen(chatId, store, onBack, isTwoPane, onToggleSidebar, sidebarCollapsed)
}

/** Home's group chat icon in the Ask box: two speech bubbles, in the microphone's colour. */
@Composable
internal fun PeopleChatHomeEntry() {
    val context = LocalContext.current
    val store = remember { PeopleChatStore.get(context) }
    val state by store.state.collectAsState()
    if (!state.available) return
    SenkoIconButton(
        stringResource(R.string.people_chat_new), { store.present(PeopleChatRoute.New) },
        modifier = Modifier.testTag("home.group-chat"),
    ) { Icon(painterResource(R.drawable.home_group_chat), null, Modifier.size(SenkoIconSize.large)) }
}

/**
 * A group chat's row in History, among the person's own chats: the group icon before the title, who said what last,
 * and how many messages are unread.
 */
@Composable
internal fun PeopleChatHistoryRow(chat: PeopleChat, onOpen: () -> Unit) {
    val resources = LocalContext.current.resources
    val kind = stringResource(R.string.people_chat_title_fallback)
    Row(
        // The same height as the person's own chats' rows around it.
        Modifier.fillMaxWidth().heightIn(min = HistoryRowMinHeight).clickable(role = Role.Button, onClick = onOpen)
            .testTag("history.group-chat.${chat.id}"),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f).padding(vertical = SenkoSpace.s12)) {
            val title = chat.shownTitle ?: kind
            ReadsInOwnDirection(title) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                    Icon(painterResource(R.drawable.home_group_chat), null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.primary)
                    Text(title, Modifier.weight(1f, fill = false), style = MaterialTheme.typography.titleSmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
            }
            Text(PeopleChatText.historyPreview(resources, chat), Modifier.fillMaxWidth(), color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodySmall.withContentDirection(), maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        // The slot the own chats' rows keep for their tick box.
        Box(Modifier.size(HistoryRowEndSlot), contentAlignment = Alignment.Center) {
            if (chat.hasUnread) {
                // The badge is its own screen-reader stop; here the row reads the number with the rest of its text.
                val drawn = rememberSenkoCountFormat().format(chat.unreadCount)
                Box(Modifier.clearAndSetSemantics { text = AnnotatedString(drawn) }) { SenkoBadge(chat.unreadCount) }
            }
        }
    }
}

/** The dot on History's grip while a group chat has unread messages. */
@Composable
internal fun PeopleChatUnreadDot() {
    val context = LocalContext.current
    val store = remember { PeopleChatStore.get(context) }
    val state by store.state.collectAsState()
    if (state.unreadChats == 0) return
    val spoken = stringResource(R.string.people_chat_unread)
    Box(Modifier.size(SenkoSpace.s8).background(MaterialTheme.colorScheme.primary, CircleShape).semantics { contentDescription = spoken })
}
