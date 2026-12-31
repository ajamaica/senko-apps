package com.usesenko.app.ui.peoplechat

import com.usesenko.app.ui.components.SenkoCircleButton
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.clickable
import androidx.compose.material.icons.outlined.AccountCircle
import androidx.compose.foundation.layout.RowScope
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.zIndex
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.foundation.layout.size
import com.usesenko.app.ui.components.rememberSenkoConfirmation
import com.usesenko.app.ui.theme.SenkoOpacity
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.automirrored.outlined.Logout
import androidx.compose.material.icons.outlined.AddLink
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Group
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.PersonAddAlt
import androidx.compose.material.icons.outlined.PersonRemove
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material.icons.outlined.Shuffle
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import com.usesenko.app.R
import com.usesenko.app.peoplechat.PeopleChat
import com.usesenko.app.peoplechat.PeopleChatException
import com.usesenko.app.peoplechat.PeopleChatInviteCode
import com.usesenko.app.peoplechat.PeopleChatInvitePreview
import com.usesenko.app.peoplechat.PeopleChatMember
import com.usesenko.app.peoplechat.PeopleChatRoute
import com.usesenko.app.peoplechat.PeopleChatStore
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoMark
import com.usesenko.app.ui.components.SenkoSheetScaffold
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.direction.ReadsInOwnDirection
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/** Refusals that trying again cannot change. */
private val InviteDeadEnds = setOf("invite_invalid", "chat_full", "chat_limit")

/** Runs [call]; a failure comes back as the words to show, and cancellation still stops the caller. */
private suspend fun failure(call: suspend () -> Unit): Throwable? =
    try { call(); null } catch (cancelled: CancellationException) { throw cancelled } catch (error: Exception) { error }

@Composable
private fun SheetNote(text: String, error: Boolean = false) {
    Text(text, style = if (error) SenkoType.caption else SenkoType.body,
        color = if (error) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
}

/** A few cats standing for "a group", overlapped. */
@Composable
private fun PeopleChatCats(cats: List<String>) {
    Row(horizontalArrangement = Arrangement.spacedBy(-SenkoSpace.s12)) {
        cats.forEachIndexed { index, cat ->
            // Each cat keeps a ring of paper, so the overlap reads as three and not one shape.
            Box(Modifier.zIndex((cats.size - index).toFloat()).background(MaterialTheme.colorScheme.background, CircleShape).padding(SenkoSpace.s2)) {
                PeopleCatPicture(cat, PeopleCatSize.group)
            }
        }
    }
}

/** One of the round actions under the chat's name: its icon over what it does. */
@Composable
private fun RowScope.PeopleChatSheetAction(label: String, icon: ImageVector, tag: String, onClick: () -> Unit) {
    Column(Modifier.weight(1f).testTag(tag), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
        SenkoCircleButton(icon, label, onClick)
        Text(label, style = SenkoType.emphasis(SenkoType.caption), color = MaterialTheme.colorScheme.onSurface, textAlign = TextAlign.Center,
            maxLines = 2, modifier = Modifier.clearAndSetSemantics { })
    }
}

/** What opens a group chat sheet: a few cats or a symbol, centred over a short explanation. */
@Composable
private fun PeopleChatSheetIntro(text: String, cats: List<String> = emptyList(), symbol: ImageVector? = null) {
    Column(Modifier.fillMaxWidth().padding(vertical = SenkoSpace.s8), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s16)) {
        if (symbol != null) {
            Box(Modifier.size(PeopleCatSize.group).background(MaterialTheme.colorScheme.primary.copy(alpha = SenkoOpacity.toneFill), CircleShape),
                contentAlignment = Alignment.Center) {
                Icon(symbol, null, Modifier.size(SenkoIconSize.display), tint = MaterialTheme.colorScheme.primary)
            }
        } else {
            PeopleChatCats(cats)
        }
        Text(text, style = SenkoType.body, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
    }
}

/** The person's cat in one chat: the picture, the name, and a way to get another. */
@Composable
private fun PeopleChatCatEditor(name: String, onName: (String) -> Unit, cat: String, error: String?, another: suspend () -> Unit) {
    val scope = rememberCoroutineScope()
    var shuffling by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(SenkoSpace.s16)) {
        PeopleCatPicture(cat, PeopleCatSize.hero)
        SenkoField(
            stringResource(R.string.people_chat_your_name), name, { onName(it.take(PeopleChatInviteCode.NAME_LENGTH)) },
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words, autoCorrectEnabled = false),
            isError = error != null, supportingText = error ?: stringResource(R.string.people_chat_your_name_help),
            testTag = "people-chat.name-field",
        )
        SenkoActionButton(
            stringResource(R.string.people_chat_another_cat), Icons.Outlined.Shuffle,
            onClick = {
                shuffling = true
                scope.launch {
                    try { another() } finally { shuffling = false }
                }
            },
            kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, loading = shuffling,
        )
    }
}

/** What a group chat is, for someone about to start one: the link, the cats, Senko, and who can read the messages. */
@Composable
private fun PeopleChatHowItWorks() {
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
        Text(stringResource(R.string.people_chat_how), Modifier.padding(top = SenkoSpace.s8).semantics { heading() },
            style = SenkoType.emphasis(SenkoType.caption), color = colors.onSurfaceVariant)
        Column(Modifier.fillMaxWidth().senkoCard(large = true)) {
            // The line between two rows starts where their words do.
            val inset = Modifier.padding(start = SenkoSpace.s16 + SenkoIconSize.display + SenkoSpace.s12)
            PeopleChatHowRow(R.string.people_chat_how_link, R.string.people_chat_how_link_detail) {
                Icon(Icons.Outlined.Link, null, Modifier.size(SenkoIconSize.control), tint = colors.primary)
            }
            HorizontalDivider(inset, thickness = SenkoBorder.hairline, color = colors.outlineVariant)
            PeopleChatHowRow(R.string.people_chat_how_cat, R.string.people_chat_how_cat_detail) {
                PeopleCatPicture("sage-ginger", PeopleCatSize.message)
            }
            HorizontalDivider(inset, thickness = SenkoBorder.hairline, color = colors.outlineVariant)
            PeopleChatHowRow(R.string.people_chat_how_senko, R.string.people_chat_how_senko_detail) { SenkoMark() }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            Icon(Icons.Outlined.Lock, null, Modifier.size(SenkoIconSize.small), tint = colors.onSurfaceVariant)
            Text(stringResource(R.string.people_chat_server_note), style = SenkoType.caption, color = colors.onSurfaceVariant)
        }
    }
}

/** One thing a group chat does: a round picture, its name and a line about it. */
@Composable
private fun PeopleChatHowRow(title: Int, detail: Int, picture: @Composable () -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s12).semantics(mergeDescendants = true) { },
        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12),
    ) {
        Box(Modifier.size(SenkoIconSize.display).background(MaterialTheme.colorScheme.primary.copy(alpha = SenkoOpacity.toneFill), CircleShape),
            contentAlignment = Alignment.Center) { picture() }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s2)) {
            Text(stringResource(title), style = SenkoType.emphasis(SenkoType.body), color = MaterialTheme.colorScheme.onSurface)
            Text(stringResource(detail), style = SenkoType.footnote, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** Starts a group chat. Joining one is what an invitation link opens, not something to do from here. */
@Composable
internal fun PeopleChatNewSheet(store: PeopleChatStore) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var title by rememberSaveable { mutableStateOf("") }
    var working by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    SenkoSheetScaffold(
        stringResource(R.string.people_chat_new), "people-chat.new-close", { store.present(null) },
        // One button, held at the foot of the sheet.
        fitsContent = true,
        footer = {
            SenkoActionButton(
                stringResource(R.string.people_chat_start), Icons.Outlined.Group,
                onClick = {
                    if (!working) {
                        working = true
                        error = null
                        scope.launch {
                            val failed = failure { store.present(PeopleChatRoute.Chat(store.create(title).id)) }
                            error = failed?.let { context.getString(PeopleChatText.error(it)) }
                            working = false
                        }
                    }
                },
                loading = working, fillWidth = true, modifier = Modifier.testTag("people-chat.create"),
            )
        },
    ) {
        // The one field first, so it is at the top of the sheet when the keyboard lifts it.
        SenkoField(stringResource(R.string.people_chat_name), title, { title = it.take(PeopleChatInviteCode.TITLE_LENGTH) },
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
            supportingText = stringResource(R.string.people_chat_name_help), testTag = "people-chat.title-field")
        error?.let { SheetNote(it, error = true) }
        PeopleChatHowItWorks()
    }
}

/** What an invitation link opens: which chat, who invited, the cat the person would be, and Join. */
@Composable
internal fun PeopleChatJoinSheet(code: String, store: PeopleChatStore) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var preview by remember { mutableStateOf<PeopleChatInvitePreview?>(null) }
    var name by rememberSaveable { mutableStateOf("") }
    var cat by rememberSaveable { mutableStateOf("sage-white") }
    var blocked by remember { mutableStateOf<String?>(null) }
    // The invitation itself is no good; anything else can be tried again.
    var final by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var working by remember { mutableStateOf(false) }

    /** [another]: the person asked for a different cat; otherwise a name they already typed is kept. */
    suspend fun load(another: Boolean = false): Throwable? {
        val failed = failure {
            val fresh = store.preview(code)
            if (fresh.joined) {
                // Already in this chat: the link just opens it.
                store.present(PeopleChatRoute.Chat(store.join(code, null, null).id))
                return@failure
            }
            preview = fresh
            if (another || name.isBlank()) {
                name = fresh.suggestion.name
                cat = fresh.suggestion.cat
            }
            blocked = null
            error = null
        } ?: return null
        val text = context.getString(PeopleChatText.error(failed))
        if (preview == null) {
            blocked = text
            final = (failed as? PeopleChatException)?.code in InviteDeadEnds
        } else error = text
        return failed
    }
    LaunchedEffect(code) {
        // A link that opened a fresh install arrives before the app has its Senko session: a few quiet tries first.
        repeat(5) {
            val failed = load() ?: return@LaunchedEffect
            if ((failed as? PeopleChatException)?.status != 0) return@LaunchedEffect
            blocked = null
            kotlinx.coroutines.delay(2_000)
        }
        load()
    }

    SenkoSheetScaffold(
        stringResource(R.string.people_chat_join_title), "people-chat.join-close", { store.present(null) },
        footer = {
            if (blocked != null && final) {
                SenkoActionButton(stringResource(R.string.common_close), Icons.Outlined.Close, { store.present(null) },
                    kind = SenkoActionKind.Secondary, fillWidth = true)
            } else if (blocked != null) {
                SenkoActionButton(
                    stringResource(R.string.people_chat_try_again), Icons.Outlined.Refresh,
                    onClick = {
                        working = true
                        scope.launch {
                            try { load() } finally { working = false }
                        }
                    },
                    loading = working, fillWidth = true, modifier = Modifier.testTag("people-chat.join-retry"),
                )
            } else {
                SenkoActionButton(
                    stringResource(R.string.people_chat_join), Icons.Outlined.PersonAddAlt,
                    onClick = {
                        working = true
                        error = null
                        scope.launch {
                            val failed = failure { store.present(PeopleChatRoute.Chat(store.join(code, name, cat).id)) }
                            if (failed != null) {
                                val text = context.getString(PeopleChatText.error(failed))
                                if ((failed as? PeopleChatException)?.code in InviteDeadEnds) { blocked = text; final = true } else error = text
                            }
                            working = false
                        }
                    },
                    enabled = preview != null && name.isNotBlank(), loading = working, fillWidth = true,
                    modifier = Modifier.testTag("people-chat.join"),
                )
            }
        },
    ) {
        val shown = preview
        val stopped = blocked
        when {
            stopped != null -> {
                Icon(Icons.Outlined.Link, null, Modifier.heightIn(min = SenkoIconSize.display), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(stopped, style = SenkoType.body, color = MaterialTheme.colorScheme.onSurface)
            }
            shown != null -> {
                Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) { }, verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
                    val title = shown.title?.takeIf { it.isNotEmpty() } ?: stringResource(R.string.people_chat_title_fallback)
                    ReadsInOwnDirection(title) { Text(title, style = SenkoType.title, color = MaterialTheme.colorScheme.onSurface) }
                    Text(PeopleChatText.joinSummary(context.resources, shown), style = SenkoType.footnote, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                PeopleChatCatEditor(name, { name = it }, cat, error) { load(another = true) }
                Text(stringResource(R.string.people_chat_server_note), style = SenkoType.caption, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            else -> Box(Modifier.fillMaxWidth().heightIn(min = SenkoControl.hitArea * 3), contentAlignment = Alignment.Center) { SenkoSpinner() }
        }
    }
}

/** The chat's invitation link: share it, copy it, or make a new one. */
@Composable
internal fun PeopleChatInviteSheet(chatId: String, store: PeopleChatStore, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val state by store.state.collectAsState()
    // Seconds an earlier link (made before this sheet, so it cannot be shown again) still works; null while asking.
    var earlier by remember { mutableStateOf<Int?>(null) }
    var working by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    // Read through the state so a new link redraws the sheet.
    val invite = state.invites[chatId]?.let { store.invite(chatId) }
    // "Copied" belongs to the link it was tapped on: a new link starts without it.
    val copied = key(invite?.url) { rememberSenkoConfirmation(stringResource(R.string.image_copied_toast)) }

    fun make() {
        working = true
        error = null
        scope.launch {
            failure { store.makeInvite(chatId) }?.let {
                error = context.getString(PeopleChatText.error(it))
                if (earlier == null) earlier = 0
            }
            working = false
        }
    }
    LaunchedEffect(chatId) {
        if (invite != null) return@LaunchedEffect
        val life = store.inviteLife(chatId)
        // No link out there: nothing is lost by making one straight away. Unknown (no answer): the person decides.
        if (life == 0) make() else earlier = life ?: 0
    }

    SenkoSheetScaffold(
        stringResource(R.string.people_chat_invite_people), "people-chat.invite-close", onDismiss,
        footer = {
            Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                if (invite != null) {
                    SenkoActionButton(
                        stringResource(R.string.people_chat_share_link), Icons.Outlined.Share,
                        onClick = {
                            // The system sheet: Messages, Mail, Nearby Share, Copy, and whatever else can take a link.
                            val send = Intent(Intent.ACTION_SEND).setType("text/plain")
                                .putExtra(Intent.EXTRA_TEXT, context.getString(R.string.people_chat_share_message) + "\n" + invite.url)
                            context.startActivity(Intent.createChooser(send, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        },
                        fillWidth = true, modifier = Modifier.testTag("people-chat.share-link"),
                    )
                    SenkoActionButton(
                        stringResource(R.string.people_chat_copy_link), Icons.Outlined.ContentCopy,
                        onClick = {
                            (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager)
                                .setPrimaryClip(ClipData.newPlainText(context.getString(R.string.people_chat_invitation_link), invite.url))
                            copied.confirm()
                        },
                        kind = SenkoActionKind.Secondary, fillWidth = true, confirmation = copied,
                    )
                } else SenkoActionButton(
                    stringResource(R.string.people_chat_make_link), Icons.Outlined.AddLink, ::make,
                    enabled = earlier != null, loading = working, fillWidth = true, modifier = Modifier.testTag("people-chat.make-link"),
                )
            }
        },
    ) {
        val waited = earlier
        when {
            invite != null -> {
                PeopleChatSheetIntro(
                    stringResource(R.string.people_chat_invite_body, PeopleChatText.linkLife(context.resources, store.inviteSecondsLeft(chatId))),
                    symbol = Icons.Outlined.Link,
                )
                Text(
                    invite.url, style = SenkoType.footnote, color = MaterialTheme.colorScheme.onSurface, maxLines = 1, overflow = TextOverflow.MiddleEllipsis,
                    modifier = Modifier.fillMaxWidth().senkoCard().padding(SenkoSpace.s14).testTag("people-chat.invite-link"),
                )
                // Replacing the link is the rare choice, so it sits apart from Share and Copy and says what it costs.
                Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
                    SenkoActionButton(stringResource(R.string.people_chat_make_new_link), Icons.Outlined.AddLink, ::make,
                        kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, loading = working, modifier = Modifier.testTag("people-chat.make-link"))
                    Text(stringResource(R.string.people_chat_new_link_note), style = SenkoType.caption, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            waited != null -> PeopleChatSheetIntro(
                if (waited > 0) stringResource(R.string.people_chat_earlier_link, PeopleChatText.linkLife(context.resources, waited))
                else stringResource(R.string.people_chat_make_link_body),
                symbol = Icons.Outlined.Link,
            )
            else -> Box(Modifier.fillMaxWidth().heightIn(min = SenkoControl.hitArea * 2), contentAlignment = Alignment.Center) { SenkoSpinner() }
        }
        error?.let { SheetNote(it, error = true) }
    }
}

/**
 * Everything about the chat in one sheet, opened from its title: who is in it, the invitation, its name, the person's
 * own cat, and Leave.
 */
@Composable
internal fun PeopleChatPeopleSheet(chatId: String, store: PeopleChatStore, startOnProfile: Boolean = false, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val state by store.state.collectAsState()
    val chat = state.chat(chatId)
    var title by rememberSaveable { mutableStateOf("") }
    var filled by rememberSaveable { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    var confirmLeave by remember { mutableStateOf(false) }
    var editingProfile by rememberSaveable { mutableStateOf(startOnProfile) }
    var inviting by rememberSaveable { mutableStateOf(false) }
    var renaming by rememberSaveable { mutableStateOf(false) }
    var removing by remember { mutableStateOf<PeopleChatMember?>(null) }

    // Filled once the chat is known (it may still be loading when the sheet opens).
    LaunchedEffect(chat == null) {
        if (chat != null && !filled) {
            title = chat.title.orEmpty()
            filled = true
        }
    }
    val newTitle = title.trim()
    // A chat's name can be changed, not removed.
    val titleChanged = chat != null && newTitle.isNotEmpty() && newTitle != chat.title.orEmpty()

    SenkoSheetScaffold(
        stringResource(R.string.people_chat_title_fallback), "people-chat.people-close", onDismiss,
        footer = {
            if (titleChanged) SenkoActionButton(
                stringResource(R.string.people_chat_save), Icons.Outlined.Check,
                onClick = {
                    saving = true
                    error = null
                    scope.launch {
                        val failed = failure { store.rename(chatId, newTitle) }
                        if (failed == null) { title = newTitle; renaming = false } else error = context.getString(PeopleChatText.error(failed))
                        saving = false
                    }
                },
                loading = saving, fillWidth = true, modifier = Modifier.testTag("people-chat.save"),
            )
        },
    ) {
        if (chat == null) {
            Box(Modifier.fillMaxWidth().heightIn(min = SenkoControl.hitArea * 2), contentAlignment = Alignment.Center) { SenkoSpinner() }
        } else {
            // Who the chat is: its cats, its name, how many are here.
            Column(Modifier.fillMaxWidth().padding(vertical = SenkoSpace.s8), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
                PeopleChatCats(chat.members.take(4).map { it.cat })
                Text(chat.shownTitle ?: stringResource(R.string.people_chat_title_fallback), Modifier.padding(top = SenkoSpace.s12).semantics { heading() },
                    style = SenkoType.title, color = MaterialTheme.colorScheme.onSurface, textAlign = TextAlign.Center)
                val count = stringResource(R.string.people_chat_people_of, chat.members.size)
                Text(
                    if (chat.othersOnline > 0) "$count · " + stringResource(R.string.people_chat_online_count, chat.othersOnline) else count,
                    style = SenkoType.footnote, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center,
                )
            }
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top) {
                PeopleChatSheetAction(stringResource(R.string.people_chat_invite_people), Icons.Outlined.Share, "people-chat.invite") { inviting = true }
                PeopleChatSheetAction(stringResource(R.string.office_rename), Icons.Outlined.Edit, "people-chat.rename") { renaming = true }
                PeopleChatSheetAction(stringResource(R.string.people_chat_your_profile), Icons.Outlined.AccountCircle, "people-chat.edit-profile") {
                    editingProfile = true
                }
            }
            if (renaming) SenkoField(stringResource(R.string.people_chat_name), title, { title = it.take(PeopleChatInviteCode.TITLE_LENGTH) },
                supportingText = stringResource(R.string.people_chat_name_change_help), testTag = "people-chat.rename-field")
            error?.let { SheetNote(it, error = true) }
            Text(stringResource(R.string.people_chat_people_in_chat), Modifier.padding(top = SenkoSpace.s8).semantics { heading() },
                style = SenkoType.emphasis(SenkoType.caption), color = MaterialTheme.colorScheme.onSurfaceVariant)
            Column(Modifier.fillMaxWidth().senkoCard().padding(horizontal = SenkoSpace.s14)) {
                Row(
                    Modifier.fillMaxWidth().heightIn(min = SenkoControl.hitArea + SenkoSpace.s12).clickable(role = Role.Button) { inviting = true },
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12),
                ) {
                    Box(Modifier.size(PeopleCatSize.row).background(MaterialTheme.colorScheme.primary.copy(alpha = SenkoOpacity.toneFill), CircleShape),
                        contentAlignment = Alignment.Center) {
                        Icon(Icons.Outlined.Add, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary)
                    }
                    Text(stringResource(R.string.people_chat_invite_people), style = SenkoType.emphasis(SenkoType.body), color = MaterialTheme.colorScheme.onSurface)
                }
                chat.members.forEach { member ->
                    HorizontalDivider(thickness = SenkoBorder.hairline, color = MaterialTheme.colorScheme.outlineVariant)
                    PeopleChatMemberRow(member, chat, edit = { editingProfile = true }) { removing = member }
                }
            }
            // The rare, final choice: after everything else, not held at the foot of the sheet.
            Box(Modifier.fillMaxWidth().padding(top = SenkoSpace.s16), contentAlignment = Alignment.Center) {
                SenkoActionButton(stringResource(R.string.people_chat_leave), Icons.AutoMirrored.Outlined.Logout, { confirmLeave = true },
                    kind = SenkoActionKind.Destructive, size = SenkoActionSize.Compact, modifier = Modifier.testTag("people-chat.leave"))
            }
        }
    }
    if (inviting) PeopleChatInviteSheet(chatId, store) { inviting = false }
    if (editingProfile) PeopleChatProfileSheet(chatId, store) { editingProfile = false }
    if (confirmLeave) SenkoDialog(
        stringResource(R.string.people_chat_leave_title), stringResource(R.string.people_chat_leave_body),
        listOf(
            SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close) { confirmLeave = false },
            SenkoDialogAction(stringResource(R.string.people_chat_leave), Icons.AutoMirrored.Outlined.Logout, SenkoActionKind.Destructive) {
                confirmLeave = false
                scope.launch {
                    val failed = failure { store.leave(chatId) }
                    if (failed == null) onDismiss() else error = context.getString(PeopleChatText.error(failed))
                }
            },
        ),
        onDismiss = { confirmLeave = false },
    )
    removing?.let { member ->
        SenkoDialog(
            stringResource(R.string.people_chat_remove_title, member.name), stringResource(R.string.people_chat_remove_body),
            listOf(
                SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close) { removing = null },
                SenkoDialogAction(stringResource(R.string.people_chat_remove), Icons.Outlined.PersonRemove, SenkoActionKind.Destructive) {
                    removing = null
                    scope.launch { failure { store.remove(member, chatId) }?.let { error = context.getString(PeopleChatText.error(it)) } }
                },
            ),
            onDismiss = { removing = null },
        )
    }
}

@Composable
private fun PeopleChatMemberRow(member: PeopleChatMember, chat: PeopleChat, edit: () -> Unit, remove: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = SenkoControl.hitArea + SenkoSpace.s12), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
        PeopleCatPicture(member.cat, PeopleCatSize.row, online = member.online && !member.you)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s2)) {
            Text(member.name, style = SenkoType.emphasis(SenkoType.body), color = MaterialTheme.colorScheme.onSurface)
            val started = member.id == chat.createdBy
            val role = when {
                member.you && started -> R.string.people_chat_you_started
                member.you -> R.string.people_chat_you
                started -> R.string.people_chat_started
                else -> null
            }
            if (role != null) Text(stringResource(role), style = SenkoType.caption, color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (member.online && !member.you) Text(stringResource(R.string.people_chat_online), style = SenkoType.caption,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (member.you) SenkoIconButton(Icons.Outlined.Edit, stringResource(R.string.people_chat_edit_profile), edit)
        else if (chat.isMine) SenkoIconButton(
            Icons.Outlined.PersonRemove, stringResource(R.string.people_chat_remove_title, member.name), remove, tone = SenkoIconTone.Error,
        )
    }
}

/** The person's own cat in this chat: its picture and name. */
@Composable
internal fun PeopleChatProfileSheet(chatId: String, store: PeopleChatStore, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val state by store.state.collectAsState()
    val me = state.chat(chatId)?.me
    var name by rememberSaveable { mutableStateOf("") }
    var cat by rememberSaveable { mutableStateOf("") }
    var filled by rememberSaveable { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    LaunchedEffect(me == null) {
        if (me != null && !filled) {
            name = me.name
            cat = me.cat
            filled = true
        }
    }
    val changed = me != null && filled && (name != me.name || cat != me.cat)

    SenkoSheetScaffold(
        stringResource(R.string.people_chat_your_profile), "people-chat.profile-close", onDismiss,
        footer = {
            SenkoActionButton(
                stringResource(R.string.people_chat_save), Icons.Outlined.Check,
                onClick = {
                    val before = me ?: return@SenkoActionButton
                    saving = true
                    error = null
                    scope.launch {
                        val failed = failure { store.setProfile(chatId, name.takeIf { it != before.name }, cat.takeIf { it != before.cat }) }
                        saving = false
                        if (failed == null) onDismiss() else error = context.getString(PeopleChatText.error(failed))
                    }
                },
                enabled = changed && name.isNotBlank(), loading = saving, fillWidth = true, modifier = Modifier.testTag("people-chat.profile-save"),
            )
        },
    ) {
        PeopleChatCatEditor(name, { name = it }, cat, error) {
            failure {
                val suggestion = store.suggestion(chatId)
                name = suggestion.name
                cat = suggestion.cat
            }
        }
    }
}
