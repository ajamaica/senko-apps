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
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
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
import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoTone
import com.usesenko.app.ui.direction.ReadsInOwnDirection
import com.usesenko.app.ui.direction.withContentDirection
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace

/**
 * The group chat screens over the app, mounted once at the root: New and Join as sheets, a chat as a full window.
 * It also keeps the store listening while the app is in front with a Senko session.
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
        if (PeopleChatLaunch.screen in setOf("people", "invite", "profile")) store.present(PeopleChatRoute.Chat(PeopleChatFixture.TRIP_ID))
    }
    when (val route = state.route) {
        PeopleChatRoute.New -> PeopleChatNewSheet(store)
        is PeopleChatRoute.Join -> key(route.code) { PeopleChatJoinSheet(route.code, store) }
        is PeopleChatRoute.Chat -> Dialog(
            onDismissRequest = { store.present(null) },
            properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
        ) { key(route.id) { PeopleChatScreen(route.id, store) { store.present(null) } } }
        null -> Unit
    }
}

/** Home's group chat icon in the Ask box: two cats, quieter than the microphone beside it and as tall. */
@Composable
internal fun PeopleChatHomeEntry() {
    val context = LocalContext.current
    val store = remember { PeopleChatStore.get(context) }
    val state by store.state.collectAsState()
    if (!state.available) return
    SenkoIconButton(
        stringResource(R.string.people_chat_new), { store.present(PeopleChatRoute.New) },
        modifier = Modifier.testTag("home.group-chat"), tone = SenkoIconTone.Muted,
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
            if (chat.hasUnread) SenkoBadge(chat.unreadCount.toString(), SenkoTone.Ember)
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
