package com.usesenko.app.ui.peoplechat

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ArrowUpward
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Group
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.clickable
import androidx.compose.runtime.produceState
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil.compose.AsyncImage
import com.usesenko.app.peoplechat.PeopleChatFile
import com.usesenko.app.ui.chat.asPreviewItem
import com.usesenko.app.ui.chat.UserAttachmentList
import com.usesenko.app.ui.chat.messages.FileGlyph
import com.usesenko.app.ui.chat.messages.MessageIcons
import com.usesenko.app.ui.components.ImageGalleryItem
import com.usesenko.app.ui.components.ImageGalleryViewer
import com.usesenko.app.ui.sandbox.FileItem
import com.usesenko.app.ui.sandbox.FilePreviewScreen
import java.io.File
import android.net.Uri
import com.usesenko.app.R
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import com.usesenko.app.peoplechat.PeopleChat
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material3.Icon
import com.usesenko.app.ui.chat.AssistantMessageView
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Stop
import com.usesenko.app.peoplechat.PeopleChatSenko
import com.usesenko.app.peoplechat.PeopleChatSenkoNotice
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.peoplechat.PeopleChatInviteCode
import com.usesenko.app.peoplechat.PeopleChatLaunch
import com.usesenko.app.peoplechat.PeopleChatMessage
import com.usesenko.app.peoplechat.PeopleChatOutgoing
import com.usesenko.app.peoplechat.PeopleChatStore
import com.usesenko.app.ui.chat.ComposerFieldDecoration
import com.usesenko.app.ui.chat.ComposerMetrics
import com.usesenko.app.ui.chat.ComposerSendButton
import com.usesenko.app.ui.chat.ComposerSendState
import com.usesenko.app.ui.chat.composerSurface
import com.usesenko.app.ui.chat.composerTextStyle
import com.usesenko.app.ui.chat.rememberChatInputFontScale
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.components.SenkoMark
import com.usesenko.app.ui.components.SenkoNavigationBar
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.direction.ReadsInOwnDirection
import com.usesenko.app.ui.direction.withContentDirection
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import kotlinx.coroutines.launch

/** The widest the messages and the composer grow on a tablet. */
private val PeopleChatMaxWidth = 720.dp

/** One group chat: everyone's messages, the server's event lines, Senko's answers, and the composer. */
@Composable
internal fun PeopleChatScreen(chatId: String, store: PeopleChatStore, onClose: () -> Unit) {
    val state by store.state.collectAsState()
    val chat = state.chat(chatId)
    val messages = state.messages[chatId]
    val waiting = state.outgoing[chatId].orEmpty()
    var draft by rememberSaveable(chatId) { mutableStateOf("") }
    var showingInvite by rememberSaveable { mutableStateOf(false) }
    var showingPeople by rememberSaveable { mutableStateOf(false) }
    var startOnProfile by remember { mutableStateOf(false) }
    val resources = LocalContext.current.resources

    LaunchedEffect(chatId) {
        when (PeopleChatLaunch.takeScreen("people", "invite", "profile", "senko")) {
            "senko" -> { store.show(chatId); store.send("@senko when should we leave on Saturday?", chatId) }
            "people" -> showingPeople = true
            "profile" -> { startOnProfile = true; showingPeople = true }
            "invite" -> showingInvite = true
        }
        store.show(chatId)
    }
    DisposableEffect(chatId) { onDispose { store.hide(chatId) } }

    Column(
        Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Bottom)).testTag("people-chat.screen"),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        SenkoNavigationBar(
            title = {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(chat?.shownTitle ?: stringResource(R.string.people_chat_title_fallback), maxLines = 1, overflow = TextOverflow.Ellipsis,
                        color = MaterialTheme.colorScheme.onSurface, modifier = Modifier.semantics { heading() })
                    val online = chat?.othersOnline ?: 0
                    if (online > 0) Text(stringResource(R.string.people_chat_online_count, online), style = SenkoType.caption,
                        color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, modifier = Modifier.testTag("people-chat.online"))
                }
            },
            navigationIcon = { SenkoCloseButton(onClose, Modifier.testTag("people-chat.close")) },
            actions = {
                SenkoCircleButton(Icons.Outlined.Share, stringResource(R.string.people_chat_invite_people), { showingInvite = true },
                    Modifier.testTag("people-chat.invite"))
                SenkoCircleButton(Icons.Outlined.Group, stringResource(R.string.people_chat_people_in_chat), { showingPeople = true },
                    Modifier.testTag("people-chat.people"))
            },
        )
        Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
            when {
                messages == null -> SenkoSpinner()
                messages.isEmpty() && waiting.isEmpty() -> SenkoEmptyState(
                    title = stringResource(R.string.people_chat_invite_people),
                    message = stringResource(R.string.people_chat_empty_body),
                    icon = Icons.Outlined.Group,
                ) {
                    SenkoActionButton(stringResource(R.string.people_chat_invite_people), Icons.Outlined.Share, { showingInvite = true })
                }
                else -> PeopleChatTranscript(
                    chatId, chat, messages, waiting, chatId !in state.reachedStart, store,
                    run = state.senkoRun[chatId]?.takeIf { chatId in state.senkoWorking },
                )
            }
        }
        state.senkoNotice[chatId]?.let { notice ->
            Row(
                Modifier.widthIn(max = PeopleChatMaxWidth).fillMaxWidth().padding(start = SenkoSpace.s20, end = SenkoSpace.s8)
                    .testTag("people-chat.senko-notice"),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8),
            ) {
                Text(
                    stringResource(when (notice) {
                        PeopleChatSenkoNotice.Busy -> R.string.people_chat_senko_busy
                        PeopleChatSenkoNotice.Allowance -> R.string.people_chat_senko_allowance
                        PeopleChatSenkoNotice.Unavailable -> R.string.people_chat_senko_unavailable
                        PeopleChatSenkoNotice.NotPosted -> R.string.people_chat_senko_not_posted
                    }),
                    Modifier.weight(1f), style = SenkoType.caption, color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.people_chat_senko_dismiss), { store.dismissSenkoNotice(chatId) })
            }
        }
        if (chatId in state.senkoWorking) Row(
            Modifier.widthIn(max = PeopleChatMaxWidth).fillMaxWidth().padding(horizontal = SenkoSpace.s20).padding(bottom = SenkoSpace.s4)
                .testTag("people-chat.senko-working"),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8),
        ) {
            SenkoMark(SenkoIconSize.inline)
            Text(
                stringResource(R.string.people_chat_senko_working_you), Modifier.weight(1f),
                style = SenkoType.caption, color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            SenkoActionButton(
                stringResource(R.string.people_chat_senko_stop), Icons.Outlined.Stop, { store.stopSenko(chatId) },
                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
            )
        } else PeopleChatText.doing(state.activity[chatId].orEmpty(), chat)?.let { doing ->
            Text(
                PeopleChatText.doingText(resources, doing), style = SenkoType.caption, color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.widthIn(max = PeopleChatMaxWidth).fillMaxWidth()
                    .padding(horizontal = SenkoSpace.s20).padding(bottom = SenkoSpace.s4).testTag("people-chat.activity"),
            )
        }
        PeopleChatComposer(
            draft,
            onChange = { typed ->
                val text = typed.take(PeopleChatInviteCode.MESSAGE_LENGTH)
                draft = text
                store.typed(chatId, text.isEmpty())
            },
            onSend = {
                store.send(draft, chatId)
                draft = ""
            },
            // Starts the message with the mention, once.
            onAskSenko = { if (!PeopleChatSenko.calls(draft)) draft = PeopleChatSenko.MENTION + " " + draft },
        )
    }
    if (showingInvite) PeopleChatInviteSheet(chatId, store) { showingInvite = false }
    if (showingPeople) PeopleChatPeopleSheet(chatId, store, startOnProfile) { showingPeople = false; startOnProfile = false }
}

@Composable
private fun PeopleChatTranscript(
    chatId: String, chat: PeopleChat?, messages: List<PeopleChatMessage>, waiting: List<PeopleChatOutgoing>,
    hasEarlier: Boolean, store: PeopleChatStore, run: ChatMessage?,
) {
    val list = rememberLazyListState()
    val scope = rememberCoroutineScope()
    var loadingEarlier by remember { mutableStateOf(false) }
    var placed by remember(chatId) { mutableStateOf(false) }
    // The newest message stays in view: when the chat opens, and when one arrives or is sent.
    // Someone reading earlier messages is left where they are, unless the new message is their own.
    val sending = waiting.size
    var sent by remember(chatId) { mutableStateOf(sending) }
    LaunchedEffect(messages.lastOrNull()?.id, sending, run?.toolBlocks?.size) {
        val last = messages.size + waiting.size - 1 + (if (hasEarlier) 1 else 0) + if (run == null) 0 else 1
        if (last < 0) return@LaunchedEffect
        val atEnd = !list.canScrollForward || (list.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0) >= list.layoutInfo.totalItemsCount - 3
        when {
            !placed -> list.scrollToItem(last)
            atEnd || sending > sent || run != null -> list.animateScrollToItem(last)
        }
        sent = sending
        placed = true
    }
    // The keyboard coming up shortens the list: the newest message stays above it.
    LaunchedEffect(list) {
        var height = list.layoutInfo.viewportSize.height
        snapshotFlow { list.layoutInfo.viewportSize.height }.collect { now ->
            val last = list.layoutInfo.totalItemsCount - 1
            if (now < height && last >= 0) list.scrollToItem(last)
            height = now
        }
    }
    LazyColumn(
        Modifier.fillMaxSize(), state = list, horizontalAlignment = Alignment.CenterHorizontally,
        contentPadding = androidx.compose.foundation.layout.PaddingValues(start = SenkoSpace.s16, end = SenkoSpace.s16, top = SenkoSpace.s12, bottom = SenkoSpace.s8),
    ) {
        if (hasEarlier) item(key = "earlier") {
            Box(Modifier.fillMaxWidth().padding(bottom = SenkoSpace.s12), contentAlignment = Alignment.Center) {
                SenkoActionButton(
                    stringResource(R.string.people_chat_earlier_messages), Icons.Outlined.ArrowUpward,
                    onClick = {
                        if (!loadingEarlier) {
                            loadingEarlier = true
                            scope.launch {
                                try { store.loadEarlier(chatId) } finally { loadingEarlier = false }
                            }
                        }
                    },
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, loading = loadingEarlier,
                )
            }
        }
        itemsIndexed(messages, key = { _, message -> message.id }) { index, message ->
            Box(Modifier.widthIn(max = PeopleChatMaxWidth).fillMaxWidth()) {
                PeopleChatMessageRow(message, chat, startsRun = index == 0 || !PeopleChatText.sameRun(messages[index - 1], message), store = store)
            }
        }
        items(waiting, key = { it.id.toString() }) { item ->
            Box(Modifier.widthIn(max = PeopleChatMaxWidth).fillMaxWidth()) {
                PeopleChatOutgoingRow(item, retry = { store.retry(item, chatId) }, discard = { store.discard(item, chatId) })
            }
        }
        // What Senko is doing, in the flow of the chat: only this person sees it, since it can show their own files
        // and commands.
        if (run != null) item(key = "senko-run") {
            Box(Modifier.widthIn(max = PeopleChatMaxWidth).fillMaxWidth()) { PeopleChatSenkoRun(run) }
        }
    }
}

@Composable
private fun PeopleChatComposer(draft: String, onChange: (String) -> Unit, onSend: () -> Unit, onAskSenko: () -> Unit) {
    val canSend = draft.isNotBlank()
    val interactions = remember { MutableInteractionSource() }
    val scale = rememberChatInputFontScale()
    val placeholder = stringResource(R.string.people_chat_message_everyone)
    // The chat's own composer: the words above, the send circle on its own row below them.
    Column(
        Modifier.widthIn(max = PeopleChatMaxWidth).fillMaxWidth().padding(horizontal = SenkoSpace.s12).padding(top = SenkoSpace.s8, bottom = SenkoSpace.s8)
            .composerSurface().padding(top = ComposerMetrics.topInset),
    ) {
        BasicTextField(
            value = draft, onValueChange = onChange,
            modifier = Modifier.fillMaxWidth().heightIn(min = SenkoSpace.s24).testTag("people-chat.field"),
            // Each paragraph of the draft reads in its own direction (an English message in an Arabic UI).
            textStyle = composerTextStyle(scale).withContentDirection(),
            cursorBrush = SolidColor(MaterialTheme.colorScheme.primary), maxLines = 6, interactionSource = interactions,
            decorationBox = { inner ->
                ComposerFieldDecoration(
                    value = draft, innerTextField = inner, interactionSource = interactions,
                    placeholder = { Text(placeholder, style = composerTextStyle(scale), color = MaterialTheme.colorScheme.onSurfaceVariant) },
                )
            },
        )
        Row(
            Modifier.fillMaxWidth().padding(horizontal = ComposerMetrics.gutter, vertical = ComposerMetrics.rowVerticalPadding),
            horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically,
        ) {
            SenkoIconButton(
                stringResource(R.string.people_chat_ask_senko), onAskSenko, modifier = Modifier.testTag("people-chat.ask-senko"),
            ) { SenkoMark(SenkoIconSize.large) }
            ComposerSendButton(
                if (canSend) ComposerSendState.SEND else ComposerSendState.SEND_DISABLED, onSend = onSend, onStop = {},
                modifier = Modifier.testTag("people-chat.send"),
            )
        }
    }
}

/**
 * Senko at work for the person who asked, drawn as any Senko chat draws a reply in progress (its thinking, tool rows
 * and words). On their phone only: nothing of it is posted.
 */
@Composable
private fun PeopleChatSenkoRun(run: ChatMessage) {
    Column(
        Modifier.fillMaxWidth().padding(top = SenkoSpace.s12).senkoCard().padding(SenkoSpace.s12).testTag("people-chat.senko-run"),
        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            Icon(Icons.Outlined.Lock, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(stringResource(R.string.people_chat_senko_only_you), style = SenkoType.emphasis(SenkoType.caption),
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        AssistantMessageView(run)
    }
}

/**
 * The pictures and files a Senko answer carries, in its card. Each is read from the server once, by people in the
 * chat only. A picture opens large; a file opens in the app's own preview.
 */
@Composable
private fun PeopleChatAnswerFiles(chatId: String, files: List<PeopleChatFile>, store: PeopleChatStore) {
    var shown by remember { mutableStateOf<File?>(null) }
    var opened by remember { mutableStateOf<FileItem?>(null) }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
        files.filter { it.isPicture }.forEach { file ->
            // Null: still reading. A picture that cannot be read shows as a tile to try again from.
            val local by produceState<Result<File>?>(null, chatId, file.id) {
                value = store.localFile(chatId, file)?.let { Result.success(it) } ?: Result.failure(IllegalStateException())
            }
            val picture = local?.getOrNull()
            when {
                picture != null -> AsyncImage(
                    model = picture, contentDescription = file.name, contentScale = ContentScale.FillWidth,
                    modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(SenkoRadius.md)).clickable { shown = picture }
                        .testTag("people-chat.answer-picture"),
                )
                local == null -> Box(
                    Modifier.fillMaxWidth().heightIn(min = SenkoSpace.s32 * 4).clip(RoundedCornerShape(SenkoRadius.md))
                        .background(MaterialTheme.colorScheme.surfaceContainer),
                    contentAlignment = Alignment.Center,
                ) { SenkoSpinner() }
                else -> PeopleChatFileTile(file, context) { scope.launch { store.localFile(chatId, file)?.let { shown = it } } }
            }
        }
        files.filterNot { it.isPicture }.forEach { file ->
            PeopleChatFileTile(file, context) { scope.launch { store.localFile(chatId, file)?.let { opened = it.asPreviewItem(file.name) } } }
        }
    }
    shown?.let { ImageGalleryViewer(listOf(ImageGalleryItem(it)), onDismiss = { shown = null }) }
    opened?.let { item ->
        Dialog(onDismissRequest = { opened = null }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
            FilePreviewScreen(item, onBack = { opened = null })
        }
    }
}

/** One file of an answer: what it is called and how large it is. */
@Composable
private fun PeopleChatFileTile(file: PeopleChatFile, context: android.content.Context, open: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().senkoCard().clickable(onClick = open).padding(SenkoSpace.s12).testTag("people-chat.answer-file"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12),
    ) {
        Icon(MessageIcons.file(FileGlyph.of(file.name)), null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Column(Modifier.weight(1f)) {
            Text(file.name, style = SenkoType.emphasis(SenkoType.body), color = MaterialTheme.colorScheme.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(android.text.format.Formatter.formatShortFileSize(context, file.size), style = SenkoType.caption, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** One stored message, drawn by its kind. A kind this version does not know (a newer app's) draws nothing. */
@Composable
internal fun PeopleChatMessageRow(message: PeopleChatMessage, chat: PeopleChat?, startsRun: Boolean, store: PeopleChatStore? = null) {
    val sender = chat?.member(message.sender)
    val names = remember(chat?.members) { chat?.members.orEmpty().map { it.name } }
    val top = if (startsRun) SenkoSpace.s12 else SenkoSpace.s4
    when {
        message.isEvent -> Text(
            message.text, Modifier.fillMaxWidth().padding(vertical = SenkoSpace.s8), style = SenkoType.caption,
            color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center,
        )
        message.isSenko -> Column(
            Modifier.fillMaxWidth().padding(top = SenkoSpace.s12).senkoCard(accent = true).padding(SenkoSpace.s14),
            verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                SenkoMark(SenkoIconSize.inline)
                Text("Senko", style = SenkoType.emphasis(SenkoType.caption), color = MaterialTheme.colorScheme.onSurface)
                if (sender != null) Text(stringResource(R.string.people_chat_asked_by, sender.name), style = SenkoType.caption,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            // The answer's words, and the cards that only draw what is written in them. Nothing in the words loads or opens.
            val pieces = remember(message.text) { PeopleChatSenko.pieces(message.text, RichBlockRegistry.languages) }
            pieces.forEach { piece ->
                when (piece) {
                    is PeopleChatSenko.Piece.Words -> SelectionContainer {
                        Text(PeopleChatText.answer(piece.text), style = SenkoType.body.withContentDirection(), color = MaterialTheme.colorScheme.onSurface)
                    }
                    is PeopleChatSenko.Piece.Card -> {
                        val renderer = RichBlockRegistry.renderer(piece.language)
                        if (renderer != null && RichBlockRegistry.accepts(renderer, piece.body)) renderer.Render(piece.body)
                    }
                }
            }
            if (message.files.isNotEmpty() && store != null && chat != null) PeopleChatAnswerFiles(chat.id, message.files, store)
        }
        message.isText && sender?.you == true -> {
            val spoken = stringResource(R.string.people_chat_you_said, message.text)
            Column(Modifier.fillMaxWidth().padding(start = SenkoSpace.s32 + SenkoSpace.s16, top = top),
                horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(SenkoSpace.s6)) {
                PeopleChatCarried(message, chat, store, Alignment.End)
                // A message of pictures or files only has no words to draw.
                if (message.text.isNotEmpty()) Box(Modifier.semantics { contentDescription = spoken }) {
                    PeopleChatBubble(message.text, ChatColors.userBubble, Modifier.clearAndSetSemantics { }, names)
                }
            }
        }
        message.isText -> Row(
            // The files of a message stay their own buttons.
            Modifier.fillMaxWidth().padding(end = SenkoSpace.s32, top = top).semantics(mergeDescendants = message.files.isEmpty()) { },
            horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8),
        ) {
            if (startsRun && sender != null) PeopleCatPicture(sender.cat, PeopleCatSize.message, online = sender.online)
            else Spacer(Modifier.width(PeopleCatSize.message))
            Column(Modifier.weight(1f, fill = false), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
                if (startsRun) Text(sender?.name ?: stringResource(R.string.people_chat_someone_left),
                    style = SenkoType.emphasis(SenkoType.caption), color = MaterialTheme.colorScheme.onSurfaceVariant)
                Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s6)) {
                    PeopleChatCarried(message, chat, store, Alignment.Start)
                    if (message.text.isNotEmpty()) PeopleChatBubble(message.text, MaterialTheme.colorScheme.surfaceContainer, names = names)
                }
            }
        }
    }
}

/**
 * The pictures and files a person's message carries, as the regular chat draws a sent message's: its tiles, above
 * the words, with its picture viewer. Pictures are read from the server as the row shows; any other file when it is
 * opened.
 */
@Composable
private fun PeopleChatCarried(message: PeopleChatMessage, chat: PeopleChat?, store: PeopleChatStore?, alignment: Alignment.Horizontal) {
    if (message.files.isEmpty() || store == null || chat == null) return
    val pictures = remember(message.files) { message.files.filter { it.isPicture } }
    val others = remember(message.files) { message.files.filterNot { it.isPicture } }
    val scope = rememberCoroutineScope()
    var opened by remember { mutableStateOf<FileItem?>(null) }
    val local by produceState(emptyMap<String, File>(), chat.id, pictures) {
        pictures.forEach { file -> store.localFile(chat.id, file)?.let { value = value + (file.id to it) } }
    }
    UserAttachmentList(
        // A picture still on its way is its empty tile.
        imageUris = pictures.map { local[it.id]?.let(Uri::fromFile) ?: Uri.EMPTY },
        allFileNames = pictures.map { it.name } + others.map { it.name },
        nonImageUris = others.map { Uri.fromParts(CARRIED_FILE, it.id, null) },
        alignment = alignment,
        onPreviewFile = { uri, _ ->
            others.firstOrNull { it.id == uri.schemeSpecificPart }?.let { file ->
                scope.launch { store.localFile(chat.id, file)?.let { opened = it.asPreviewItem(file.name) } }
            }
        },
    )
    opened?.let { item ->
        Dialog(onDismissRequest = { opened = null }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
            FilePreviewScreen(item, onBack = { opened = null })
        }
    }
}

/** Names a file of a message to its tile; the file itself is read when the tile is opened. */
private const val CARRIED_FILE = "people-chat-file"

/** A person's words in a bubble, on the text's own reading side. Plain text only: nothing in it loads or opens. */
@Composable
private fun PeopleChatBubble(text: String, fill: Color, modifier: Modifier = Modifier, names: List<String> = emptyList()) {
    val shape = RoundedCornerShape(SenkoRadius.lg)
    ReadsInOwnDirection(text) {
        SelectionContainer(modifier) {
            // The words as written, with who is called ("@senko", "@Juniper Paws") in bold.
            val words = remember(text, names) {
                buildAnnotatedString {
                    append(text)
                    PeopleChatSenko.mentions(text, names).forEach { addStyle(SpanStyle(fontWeight = FontWeight.SemiBold), it.first, it.last + 1) }
                }
            }
            Text(
                words, style = SenkoType.body.withContentDirection(), color = MaterialTheme.colorScheme.onSurface,
                // The regular chat's message bubble: its corner, outline and padding.
                modifier = Modifier.background(fill, shape).border(SenkoBorder.regular, ChatColors.toolBorder, shape)
                    .padding(horizontal = SenkoSpace.s14, vertical = SenkoSpace.s8),
            )
        }
    }
}

/** A message on its way, or one that did not get through. */
@Composable
private fun PeopleChatOutgoingRow(item: PeopleChatOutgoing, retry: () -> Unit, discard: () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(start = SenkoSpace.s32 + SenkoSpace.s16, top = SenkoSpace.s4),
        horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
        PeopleChatBubble(item.text, ChatColors.userBubble, Modifier.alpha(if (item.failed) 1f else SenkoOpacity.disabled))
        if (item.failed) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            Text(stringResource(R.string.people_chat_not_sent), style = SenkoType.caption, color = MaterialTheme.colorScheme.error)
            SenkoActionButton(stringResource(R.string.people_chat_try_again), Icons.Outlined.Refresh, retry,
                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
            SenkoActionButton(stringResource(R.string.people_chat_delete), Icons.Outlined.DeleteOutline, discard,
                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
        }
    }
}
