package com.usesenko.app.ui.peoplechat

import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import androidx.compose.runtime.CompositionLocalProvider
import android.Manifest
import android.content.pm.PackageManager
import android.text.format.Formatter
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.outlined.Info
import androidx.core.content.ContextCompat
import com.usesenko.app.peoplechat.PeopleChatSenkoFile
import com.usesenko.app.ui.chat.AttachmentChip
import com.usesenko.app.ui.chat.AttachmentSourceSheet
import com.usesenko.app.ui.chat.InputAttachment
import com.usesenko.app.ui.chat.InputCircleButton
import com.usesenko.app.ui.chat.rememberAttachmentPickers
import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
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
import androidx.compose.foundation.focusable
import androidx.compose.runtime.produceState
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil.compose.AsyncImage
import com.usesenko.app.peoplechat.PeopleChatFile
import com.usesenko.app.ui.chat.asPreviewItem
import com.usesenko.app.ui.chat.UserAttachmentList
import com.usesenko.app.ui.chat.ChatNavigationIcon
import com.usesenko.app.ui.chat.TypingIndicator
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
import com.usesenko.app.ui.components.SenkoNavigationPicker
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

/**
 * One group chat: everyone's messages, the server's event lines, Senko's answers, and the composer. It sits in the
 * chat pane, as the person's own chats do.
 *
 * @param isTwoPane shown beside History: no back arrow (the list is already there).
 * @param onToggleSidebar shows / hides History in two panes; takes the back arrow's slot.
 */
@Composable
internal fun PeopleChatScreen(
    chatId: String, store: PeopleChatStore, onBack: () -> Unit,
    isTwoPane: Boolean = false, onToggleSidebar: (() -> Unit)? = null, sidebarCollapsed: Boolean = false,
) {
    // As the regular chat does, the screen hosts its own passing notes.
    val notes = rememberSenkoPassingNoteState()
    Box(Modifier.fillMaxSize()) {
        CompositionLocalProvider(LocalSenkoPassingNotes provides notes) {
            PeopleChatScreenContent(chatId, store) { ChatNavigationIcon(isTwoPane, sidebarCollapsed, onBack, onToggleSidebar) }
        }
        SenkoPassingNoteHost(
            notes,
            Modifier.align(Alignment.BottomCenter).windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Bottom)).padding(bottom = SenkoSpace.s16),
        )
    }
}

@Composable
private fun PeopleChatScreenContent(chatId: String, store: PeopleChatStore, navigationIcon: @Composable () -> Unit) {
    val state by store.state.collectAsState()
    val chat = state.chat(chatId)
    val messages = state.messages[chatId]
    val waiting = state.outgoing[chatId].orEmpty()
    var draft by rememberSaveable(chatId) { mutableStateOf("") }
    var showingInvite by rememberSaveable { mutableStateOf(false) }
    var showingPeople by rememberSaveable { mutableStateOf(false) }
    var startOnProfile by remember { mutableStateOf(false) }
    val context = LocalContext.current
    val resources = context.resources
    val notes = LocalSenkoPassingNotes.current
    val scope = rememberCoroutineScope()
    // What the message will carry: the regular chat's own attachments, picked with its own sheet.
    var attachments by remember(chatId) { mutableStateOf(emptyList<InputAttachment>()) }
    var choosingSource by remember { mutableStateOf(false) }
    val pickers = rememberAttachmentPickers { picked ->
        if (attachments.size < PeopleChatSenko.MAX_FILES) attachments = attachments + picked
        else notes.show(resources.getQuantityString(R.plurals.chat_attach_pick_limit_items, PeopleChatSenko.MAX_FILES, PeopleChatSenko.MAX_FILES), Icons.Outlined.Info)
    }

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
            // The regular chat's title pill: the chat's name over a second line (there, the model; here, who is writing
            // or online). It opens the one sheet with everything about the chat.
            title = {
                SenkoNavigationPicker(onClick = { showingPeople = true }) {
                    Column(Modifier.testTag("people-chat.people"), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(chat?.shownTitle ?: stringResource(R.string.people_chat_title_fallback), maxLines = 1, overflow = TextOverflow.Ellipsis,
                            style = SenkoType.headline, color = MaterialTheme.colorScheme.onSurface, modifier = Modifier.semantics { heading() })
                        val online = chat?.othersOnline ?: 0
                        val doing = PeopleChatText.doing(state.activity[chatId].orEmpty(), chat)
                        Text(
                            when {
                                doing != null -> PeopleChatText.doingText(resources, doing)
                                online > 0 -> stringResource(R.string.people_chat_online_count, online)
                                else -> stringResource(R.string.people_chat_title_fallback)
                            },
                            style = SenkoType.caption, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1,
                            overflow = TextOverflow.Ellipsis, modifier = Modifier.testTag("people-chat.online"),
                        )
                    }
                }
            },
            navigationIcon = navigationIcon,
        )
        // The pane hands focus to what it shows: the messages take it, so the message box does not raise the keyboard
        // just because the chat opened.
        Box(Modifier.weight(1f).fillMaxWidth().focusable(), contentAlignment = Alignment.Center) {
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
                    run = state.senkoRun[chatId]?.takeIf { chatId in state.senkoWorking }, working = chatId in state.senkoWorking,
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
        PeopleChatComposer(
            draft,
            onChange = { typed ->
                val text = typed.take(PeopleChatInviteCode.MESSAGE_LENGTH)
                draft = text
                store.typed(chatId, text.isEmpty())
            },
            onSend = {
                val text = draft
                val picked = attachments
                draft = ""
                attachments = emptyList()
                if (picked.isEmpty()) store.send(text, chatId) else scope.launch {
                    val (files, tooLarge) = withContext(Dispatchers.IO) { PeopleChatDraftFiles.copy(context, picked) }
                    tooLarge.firstOrNull()?.let { name ->
                        notes.show(
                            resources.getString(R.string.people_chat_file_too_large, name, Formatter.formatShortFileSize(context, PeopleChatSenko.MAX_FILE_BYTES)),
                            Icons.Outlined.Info,
                        )
                    }
                    store.send(text, chatId, files)
                }
            },
            attachments = attachments, onRemove = { removed -> attachments = attachments.filter { it.id != removed.id } },
            onAttach = { choosingSource = true },
            // Starts the message with the mention, once.
            onAskSenko = { if (!PeopleChatSenko.calls(draft)) draft = PeopleChatSenko.MENTION + " " + draft },
            working = chatId in state.senkoWorking, onStop = { store.stopSenko(chatId) },
        )
    }
    if (choosingSource) AttachmentSourceSheet(
        onDismiss = { choosingSource = false },
        onCamera = {
            val granted = ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
            if (granted) pickers.launchCamera() else pickers.cameraPermission.launch(Manifest.permission.CAMERA)
        },
        onPhotos = { pickers.media.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo)) },
        onFiles = { pickers.files.launch(arrayOf("*/*")) },
    )
    if (showingInvite) PeopleChatInviteSheet(chatId, store) { showingInvite = false }
    if (showingPeople) PeopleChatPeopleSheet(chatId, store, startOnProfile) { showingPeople = false; startOnProfile = false }
}

@Composable
private fun PeopleChatTranscript(
    chatId: String, chat: PeopleChat?, messages: List<PeopleChatMessage>, waiting: List<PeopleChatOutgoing>,
    hasEarlier: Boolean, store: PeopleChatStore, run: ChatMessage?, working: Boolean,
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
    // A picture that finishes loading makes its message taller: someone at the newest message stays there.
    LaunchedEffect(list) {
        var atEnd = true
        snapshotFlow { list.isScrollInProgress to list.canScrollForward }.collect { (scrolling, more) ->
            if (scrolling) atEnd = !more
            else if (more && atEnd && placed) list.scrollToItem(list.layoutInfo.totalItemsCount - 1, Int.MAX_VALUE)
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
        if (working) item(key = "senko-run") {
            Box(Modifier.widthIn(max = PeopleChatMaxWidth).fillMaxWidth()) {
                // Before the run has anything to show: the regular chat's working line.
                PeopleChatSenkoRunCard { if (run != null) AssistantMessageView(run) else TypingIndicator() }
            }
        }
    }
}

@Composable
private fun PeopleChatComposer(
    draft: String, onChange: (String) -> Unit, onSend: () -> Unit, onAskSenko: () -> Unit, working: Boolean, onStop: () -> Unit,
    attachments: List<InputAttachment>, onRemove: (InputAttachment) -> Unit, onAttach: () -> Unit,
) {
    val canSend = draft.isNotBlank() || attachments.isNotEmpty()
    val interactions = remember { MutableInteractionSource() }
    val scale = rememberChatInputFontScale()
    val placeholder = stringResource(R.string.people_chat_message_everyone)
    // The chat's own composer: the words above, the send circle on its own row below them.
    Column(
        Modifier.widthIn(max = PeopleChatMaxWidth).fillMaxWidth().padding(horizontal = SenkoSpace.s12).padding(top = SenkoSpace.s8, bottom = SenkoSpace.s8)
            .composerSurface().padding(top = ComposerMetrics.topInset),
    ) {
        // The regular chat's own tiles for what the message will carry.
        if (attachments.isNotEmpty()) LazyRow(
            Modifier.fillMaxWidth().padding(horizontal = ComposerMetrics.gutter), horizontalArrangement = Arrangement.spacedBy(0.dp),
        ) {
            items(attachments, key = { it.id }) { attachment -> AttachmentChip(attachment, onRemove = { onRemove(attachment) }) }
        }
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
            verticalAlignment = Alignment.CenterVertically,
        ) {
            InputCircleButton(onClick = onAttach, modifier = Modifier.testTag("people-chat.attach")) {
                Icon(Icons.Default.Add, contentDescription = stringResource(R.string.office_draft_attach),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.control))
            }
            SenkoIconButton(
                stringResource(R.string.people_chat_ask_senko), onAskSenko, modifier = Modifier.testTag("people-chat.ask-senko"),
            ) { SenkoMark(SenkoIconSize.large) }
            Spacer(Modifier.weight(1f))
            // With nothing to send while Senko works, the button stops it, as the regular chat's does.
            ComposerSendButton(
                when { canSend -> ComposerSendState.SEND; working -> ComposerSendState.STOP; else -> ComposerSendState.SEND_DISABLED },
                onSend = onSend, onStop = onStop, modifier = Modifier.testTag("people-chat.send"),
            )
        }
    }
}

/**
 * Senko at work for the person who asked, in the flow of the messages: the regular chat's reply in progress (its
 * thinking, tool rows, words and working line). On their phone only: nothing of it is posted.
 */
@Composable
private fun PeopleChatSenkoRunCard(content: @Composable () -> Unit) {
    Column(
        Modifier.fillMaxWidth().padding(top = SenkoSpace.s12).senkoCard().padding(SenkoSpace.s12).testTag("people-chat.senko-run"),
        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            Icon(Icons.Outlined.Lock, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(stringResource(R.string.people_chat_senko_only_you), style = SenkoType.emphasis(SenkoType.caption),
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        content()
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
        val dim = Modifier.alpha(if (item.failed) 1f else SenkoOpacity.disabled)
        // What it carries, as the regular chat draws a sent message's files: tiles above the words.
        if (item.files.isNotEmpty()) Box(dim) {
            val pictures = item.files.filter { it.mime in PeopleChatFile.PICTURES }
            val others = item.files.filterNot { it.mime in PeopleChatFile.PICTURES }
            UserAttachmentList(
                imageUris = pictures.map { Uri.fromFile(it.file) },
                allFileNames = pictures.map { it.name } + others.map { it.name },
                nonImageUris = others.map { Uri.fromFile(it.file) },
            )
        }
        if (item.text.isNotEmpty()) PeopleChatBubble(item.text, ChatColors.userBubble, dim)
        if (item.failed) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            Text(stringResource(R.string.people_chat_not_sent), style = SenkoType.caption, color = MaterialTheme.colorScheme.error)
            SenkoActionButton(stringResource(R.string.people_chat_try_again), Icons.Outlined.Refresh, retry,
                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
            SenkoActionButton(stringResource(R.string.people_chat_delete), Icons.Outlined.DeleteOutline, discard,
                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
        }
    }
}

/** A message's picked pictures and files, copied aside on this phone so they outlast the picker's leave to read them. */
internal object PeopleChatDraftFiles {
    /** The copies, and the names of those left out for being over the server's size limit. A picture is made smaller later. */
    fun copy(context: android.content.Context, picked: List<InputAttachment>): Pair<List<PeopleChatSenkoFile>, List<String>> {
        val folder = File(context.cacheDir, "people-chat-outgoing/${UUID.randomUUID()}").apply { mkdirs() }
        val tooLarge = mutableListOf<String>()
        val files = picked.take(PeopleChatSenko.MAX_FILES).mapIndexedNotNull { index, attachment ->
            val name = attachment.fileName.replace(Regex("""[\\/\u0000-\u001f]"""), "_").trim('.', ' ').take(80).ifEmpty { "file" }
            val copy = File(folder, "$index-$name")
            val read = runCatching {
                context.contentResolver.openInputStream(attachment.uri)?.use { input -> copy.outputStream().use { input.copyTo(it) } } != null
            }.getOrDefault(false)
            when {
                !read || copy.length() == 0L -> { copy.delete(); null }
                copy.length() > PeopleChatSenko.MAX_FILE_BYTES && attachment.mimeType !in PeopleChatFile.PICTURES -> {
                    copy.delete(); tooLarge += attachment.fileName; null
                }
                else -> PeopleChatSenkoFile(name, attachment.mimeType, copy)
            }
        }
        return files to tooLarge
    }
}
