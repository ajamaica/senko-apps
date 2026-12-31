package com.usesenko.app.ui.chat

import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import androidx.activity.compose.ManagedActivityResultLauncher
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.Crossfade
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Block
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.window.PopupProperties
import androidx.core.content.ContextCompat
import com.usesenko.app.R
import com.usesenko.app.deeplink.DeepLinkCoordinator
import com.usesenko.app.speech.ReadAloudPlayer
import com.usesenko.app.speech.SpeechRecognitionManager
import com.usesenko.app.speech.ToolSpeech
import com.usesenko.app.speech.VoiceOutputState
import com.usesenko.app.ui.chat.screen.ComposerChromeRules
import com.usesenko.app.ui.chat.screen.ComposerEdit
import com.usesenko.app.ui.chat.screen.ComposerEditEffects
import com.usesenko.app.ui.chat.screen.ComposerKey
import com.usesenko.app.ui.chat.screen.ComposerKeys
import com.usesenko.app.ui.chat.screen.ComposerSend
import com.usesenko.app.ui.chat.screen.ComposerSendEffects
import com.usesenko.app.ui.chat.screen.ComposerSendRules
import com.usesenko.app.ui.chat.screen.DraftIntake
import com.usesenko.app.ui.chat.screen.KeyRoute
import com.usesenko.app.ui.chat.screen.PickerGeometry
import com.usesenko.app.ui.chat.screen.ReadRepliesFeeder
import com.usesenko.app.ui.chat.screen.ReplySpeaker
import com.usesenko.app.ui.chat.screen.SlashRows
import com.usesenko.app.ui.chat.screen.SlashTap
import com.usesenko.app.ui.chat.screen.SlashTint
import com.usesenko.app.ui.chat.screen.SlashTrailing
import com.usesenko.app.ui.chat.screen.VoiceModeEffects
import com.usesenko.app.ui.chat.screen.VoiceModeSwitch
import com.usesenko.app.ui.chat.screen.VoiceRules
import com.usesenko.app.ui.chat.voice.VoiceModePrefs
import com.usesenko.app.ui.components.ImageGalleryItem
import com.usesenko.app.ui.sandbox.FileItem
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoElevation
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.components.SenkoPassingNoteState
import com.usesenko.app.ui.components.SenkoSpinner
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch
import com.usesenko.app.ui.direction.withContentDirection
import com.usesenko.app.ui.direction.inReadingDirection

// The chat composer's pieces: the button row, the text field, the attachment strip and the two
// popups (slash commands, @-mentions). Their rules live in ui/chat/screen; these wire them to the
// ViewModel and draw them.

// ─── Button row ────────────────────────────────────────────────────────────────────────────────

/** Which part of the button row to draw: all of it under the field, or ([LEADING], [TRAILING]) beside a one-row field. */
internal enum class ComposerButtonPart { ALL, LEADING, TRAILING }

/**
 * Below the field: "+" (attachment sources), the Exit Edit pill, the language pill while recording,
 * the read-replies follower in voice mode, the mic / keyboard switch and the send circle. On a one-row composer
 * ([LocalComposerInline]) [part] draws "+" and the Exit Edit pill before the field ([ComposerButtonPart.LEADING]) or the
 * rest after it ([ComposerButtonPart.TRAILING]).
 */
@Composable
internal fun ChatComposerButtonRow(
    cameraPermissionLauncher: ManagedActivityResultLauncher<String, Boolean>,
    filePickerLauncher: ManagedActivityResultLauncher<Array<String>, List<Uri>>,
    launchCamera: () -> Unit,
    mediaPickerLauncher: ManagedActivityResultLauncher<PickVisualMediaRequest, List<Uri>>,
    performSendOrEnqueue: (String) -> Unit,
    sessionId: String,
    showAttachMenuState: MutableState<Boolean>,
    showChatMenuState: MutableState<Boolean>,
    viewModel: ChatViewModel,
    voiceUsedSinceClearState: MutableState<Boolean>,
    part: ComposerButtonPart = ComposerButtonPart.ALL,
) {
    val context = LocalContext.current
    val keyboard = LocalSoftwareKeyboardController.current
    val focus = LocalFocusManager.current
    val text by viewModel.inputText.collectAsState()
    val attachments by viewModel.attachments.collectAsState()
    val streaming by viewModel.isStreaming.collectAsState()
    val editingId by viewModel.editingMessageId.collectAsState()
    val sttAvailable by SpeechRecognitionManager.isAvailable.collectAsState()
    val sttState by SpeechRecognitionManager.state.collectAsState()
    val sttLocale by SpeechRecognitionManager.locale.collectAsState()
    var languageSheet by remember { mutableStateOf(false) }
    val voiceActive = VoiceModePrefs.isVoiceActive
    val tags = LocalComposerTags.current
    val chrome = run {
        object : com.usesenko.app.ui.chat.screen.ComposerChrome {
            override fun dismissSlashMenu() = viewModel.setInputText(viewModel.dismissSlashMenu(viewModel.inputText.value))
            override fun dismissMentionMenu() = viewModel.dismissMentionMenu()
            override fun setAttachMenu(open: Boolean) { showAttachMenuState.value = open }
            override fun setChatMenu(open: Boolean) { showChatMenuState.value = open }
            override fun hideKeyboard() { keyboard?.hide() }
            override fun clearFocus() = focus.clearFocus()
        }
    }
    val switchVoice: () -> Unit = {
        VoiceModeSwitch.press(VoiceRules.toggle(VoiceModePrefs.isVoiceActive, SpeechRecognitionManager.state.value), viewModel.showSlashMenu.value, object : VoiceModeEffects {
            override fun closeMenus(slashOpen: Boolean) {
                if (slashOpen) chrome.dismissSlashMenu()
                showAttachMenuState.value = false
                showChatMenuState.value = false
            }
            override fun stopCapture() = SpeechRecognitionManager.stopRecording()
            override fun setVoiceActive(active: Boolean) { VoiceModePrefs.isVoiceActive = active }
            override fun saveTextMode() = ComposerInputModePrefs.save(context, voice = false)
            override fun setVoiceUsed(used: Boolean) { voiceUsedSinceClearState.value = used }
            override fun refreshEngines() = SpeechRecognitionManager.clearDegradationAndRefresh()
            override fun markEnteredFromText() { VoiceModePrefs.enteredFromText = true }
        })
    }
    Row(
        modifier = if (part == ComposerButtonPart.ALL) Modifier.fillMaxWidth().padding(horizontal = ComposerMetrics.gutter, vertical = ComposerMetrics.rowVerticalPadding)
            else Modifier,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (part != ComposerButtonPart.TRAILING) Box {
            InputCircleButton(
                modifier = Modifier.testTag(tags.attach),
                onClick = { ComposerChromeRules.openAttachMenu(viewModel.showSlashMenu.value, chrome) },
            ) {
                Icon(Icons.Default.Add, contentDescription = stringResource(R.string.office_draft_attach), tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.control))
            }
            if (showAttachMenuState.value) {
                AttachmentSourceSheet(
                    onDismiss = { showAttachMenuState.value = false },
                    onCamera = {
                        val granted = ContextCompat.checkSelfPermission(context, android.Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
                        if (granted) launchCamera() else cameraPermissionLauncher.launch(android.Manifest.permission.CAMERA)
                    },
                    onPhotos = { mediaPickerLauncher.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo)) },
                    onFiles = { filePickerLauncher.launch(arrayOf("*/*")) },
                )
            }
        }
        if (part != ComposerButtonPart.TRAILING && editingId != null) ExitEditPill(tags.editExit) { viewModel.cancelEdit(); viewModel.setInputText("") }
        if (part == ComposerButtonPart.LEADING) return@Row
        if (part == ComposerButtonPart.ALL) Spacer(Modifier.weight(1f))
        if (VoiceRules.languagePillShown(sttAvailable, voiceActive, sttState)) {
            LanguagePill(VoiceRules.languageCode(sttLocale.language)) { languageSheet = true }
            Spacer(Modifier.width(6.dp))
        }
        if (languageSheet) SpeechLanguagePickerSheet(onDismiss = { languageSheet = false })
        // The app icon's "voice chat" quick action enters voice mode once. It can arrive after the
        // first composition: the app lock holds it until unlock.
        // It needs a microphone, not a live engine: the panel explains a missing one.
        val pendingChatAction by DeepLinkCoordinator.pendingChatAction.collectAsState()
        LaunchedEffect(pendingChatAction) {
            if (!SpeechRecognitionManager.hasMicrophoneHardware) return@LaunchedEffect
            if (pendingChatAction != DeepLinkCoordinator.PendingChatAction(DeepLinkCoordinator.ChatAction.START_VOICE, sessionId)) return@LaunchedEffect
            DeepLinkCoordinator.consumePendingChatAction()
            switchVoice()
        }
        if (VoiceRules.readRepliesPillShown(voiceActive, editingId != null)) ReadRepliesFollower(viewModel, sessionId)
        // Always present with a microphone: it is also the way back from the voice panel.
        if (SpeechRecognitionManager.hasMicrophoneHardware) {
            MicButton(
                isRecording = VoiceRules.micShowsRecording(voiceActive, sttState),
                localeBadge = null,
                onClick = switchVoice,
                onLongClick = { languageSheet = true },
                isVoiceActive = voiceActive,
                modifier = Modifier.testTag(tags.mic),
            )
        }
        Spacer(Modifier.width(ComposerMetrics.buttonGap))
        val sendState = ComposerSendRules.buttonState(text, attachments.size, streaming)
        val fromOutside by viewModel.draftFromOutside.collectAsState()
        ComposerSendButton(
            state = sendState,
            onSend = { performSendOrEnqueue(text) },
            onStop = { viewModel.cancelStream() },
            modifier = with(com.usesenko.app.ui.components.ObscuredTouchGuard) {
                Modifier.dropObscuredTaps(fromOutside && sendState != ComposerSendState.STOP)
            }.testTag(if (sendState == ComposerSendState.STOP) tags.stop else tags.send),
        )
    }
}

/** Leaves message edit mode without touching history (iOS editExitButton). */
@Composable
private fun ExitEditPill(tag: String?, onExit: () -> Unit) {
    Spacer(Modifier.width(8.dp))
    Surface(
        // style: exception (Chat content: the composer and the controls built into it)
        shape = RoundedCornerShape(16.dp),
        color = ChatColors.inputBg,
        modifier = (if (tag != null) Modifier.testTag(tag) else Modifier).clickable(onClick = onExit),
    ) {
        Text(
            stringResource(R.string.chat_edit_exit_button),
            Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
            ChatColors.secondaryText,
            style = MaterialTheme.typography.labelMedium,
        )
    }
}

/** Voice mode's speech language as a short code in a composer circle; tap opens the language sheet. */
@Composable
private fun LanguagePill(code: String, onClick: () -> Unit) {
    Box(
        modifier = Modifier
            .size(48.dp)
            .background(ChatColors.inputIconBg, CircleShape)
            // style: exception (Chat content: the composer and the controls built into it)
            .border(0.5.dp, ChatColors.inputIconBorder, CircleShape)
            .clip(CircleShape)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        // style: exception (Chat content: the composer and the controls built into it)
        Text(text = code, fontSize = 12.sp, fontWeight = FontWeight.Bold, color = ChatColors.primaryText)
    }
}

/**
 * Voice mode's "read replies": speaks the newest reply as it streams through [ReadRepliesFeeder],
 * fed from the streaming side-channel (the message list only changes at turn end). The trailing
 * weight balances the row's leading spacer so the row's slack is shared on both sides.
 */
@Composable
private fun RowScope.ReadRepliesFollower(viewModel: ChatViewModel, sessionId: String) {
    val context = LocalContext.current
    LaunchedEffect(Unit) { VoiceOutputState.init(context) }
    val enabled by VoiceOutputState.isEnabled.collectAsState()
    val muted by VoiceOutputState.isMuted.collectAsState()
    val readReplies = enabled && !muted
    val player = remember(sessionId) { ReadAloudPlayer(context, sessionId) }
    DisposableEffect(player) { onDispose { player.shutdown() } }
    val messages by viewModel.uiMessages.collectAsState()
    val replyId = messages.lastOrNull { it.role == "assistant" }?.id
    LaunchedEffect(replyId, readReplies) {
        if (!readReplies || replyId == null) return@LaunchedEffect
        val key = replyId.hashCode()
        val seen = VoiceModePrefs.lastSpokenAssistantKey == key
        VoiceModePrefs.lastSpokenAssistantKey = key
        var fedTotal = 0
        val feeder = ReadRepliesFeeder(object : ReplySpeaker {
            override fun stop() = player.stop()
            override fun flush() = player.flush()
            override fun announce(block: AssistantBlock) =
                player.speakQueued(ToolSpeech.announcement(name = block.toolName, argsJson = block.toolArgs, title = block.toolTitle.takeIf { it.isNotBlank() }))
            override fun append(text: String) {
                fedTotal += text.length
                // [T-android-tts-diag] Kept: a field log must show WHY nothing spoke (or that
                // feeding did happen and the fault is further down, in the player/engine).
                android.util.Log.i(
                    "ReadReplies",
                    "feeding tts +${text.length} chars (total=$fedTotal) " +
                        "live=${viewModel.streamingById.value.containsKey(replyId)} streaming=${viewModel.isStreaming.value}",
                )
                player.appendText(text)
            }
        })
        val streaming = viewModel.isStreaming.value
        if (!feeder.begin(alreadySeen = seen, streaming = streaming, live = viewModel.streamingById.value.containsKey(replyId))) {
            android.util.Log.i("ReadReplies", "suppressed: alreadySeen=$seen streamingNow=$streaming (history is never spoken)")
            return@LaunchedEffect
        }
        combine(viewModel.streamingById, viewModel.isStreaming) { stream, now -> Triple(stream[replyId]?.content, now, stream[replyId]?.toolBlocks.orEmpty()) }
            .collect { (live, now, tools) ->
                feeder.onTick(live, now, tools) { viewModel.messages.value.lastOrNull { it.id == replyId }?.content }
            }
    }
    Spacer(Modifier.weight(1f))
}

// ─── Text field ────────────────────────────────────────────────────────────────────────────────

/**
 * The composer's field (iOS placeholder "Ask Senko…"): soft and hardware Return send when the
 * preference says so, long pastes fold into chips, and the slash and mention pickers follow every
 * keystroke and caret move.
 */
@Composable
// style: exception (Chat content: the composer and the controls built into it)
internal fun ChatComposerTextField(
    chatInputFontScale: Float,
    coroutineScope: CoroutineScope,
    filteredSlashCommands: List<SlashCommand>,
    inputFocusRequester: FocusRequester,
    inputFocusedState: MutableState<Boolean>,
    lastSendTimeMsState: MutableState<Long>,
    noteSendForInputModePref: () -> Unit,
    releaseComposerAfterSend: () -> Unit,
    tracedScrollToItem: suspend (source: String, idx: Int, off: Int) -> Unit,
    userScrolledAwayState: MutableState<Boolean>,
    viewModel: ChatViewModel,
    inputFieldValueState: MutableState<TextFieldValue>,
) {
    val context = LocalContext.current
    val text by viewModel.inputText.collectAsState()
    val attachments by viewModel.attachments.collectAsState()
    val mentionOpen by viewModel.showMentionMenu.collectAsState()
    val slashOpen by viewModel.showSlashMenu.collectAsState()
    var field by inputFieldValueState
    val interactions = remember { MutableInteractionSource() }
    // Read on each composition so a Settings change applies to the next keypress.
    val sendOnEnter = com.usesenko.app.ui.settings.returnKeySendsMessage(context)
    val outgoingText = LocalComposerOutgoingText.current

    val sendFx = object : ComposerSendEffects {
        override fun runAsSlashCommand(text: String) = viewModel.tryExecuteInputAsSlashCommand(text)
        override fun stampSendTime() { lastSendTimeMsState.value = System.currentTimeMillis() }
        override fun endSlashSession() = viewModel.endSlashSessionForSend()
        override fun clearInput() = viewModel.setInputText("")
        override fun releaseComposer() = releaseComposerAfterSend()
        override fun sendMessage(text: String) = viewModel.sendPersonMessage(outgoingText(text))
        override fun noteInputMode() = noteSendForInputModePref()
        override fun followNewTurn(source: String) {
            userScrolledAwayState.value = false
            coroutineScope.launch {
                tracedScrollToItem("$source/initial", 0, 0)
                delay(com.usesenko.app.ui.chat.screen.ChatScrollRules.SECOND_PIN_DELAY_MS)
                tracedScrollToItem("$source/settle", 0, 0)
            }
        }
    }
    val returnSend: () -> Boolean = { ComposerSend.returnSend(text, attachments.size, sendFx) }
    val showValue: (TextFieldValue) -> Unit = { field = it }

    BasicTextField(
        value = field,
        onValueChange = { next ->
            ComposerEdit.apply(
                old = field, new = next, publishedText = text, nowMs = System.currentTimeMillis(), lastSendMs = lastSendTimeMsState.value,
                sendOnEnter = sendOnEnter, mentionOpen = mentionOpen,
                fx = object : ComposerEditEffects {
                    override fun captureReplacement(old: TextFieldValue, new: TextFieldValue) = captureSelectionReplacement(context, old, new)
                    override fun returnSend() { returnSend.invoke() }
                    override fun stashAsFile(pasted: String) = viewModel.stashPastedTextAsFile(pasted) != null
                    override fun stashAsPlaceholder(pasted: String) = viewModel.stashPastedText(pasted)
                    override fun showField(value: TextFieldValue) = showValue(value)
                    override fun publishText(text: String) {
                        viewModel.draftEditedByPerson()
                        viewModel.setInputText(text)
                        viewModel.updateSlashMenuState(text)
                    }
                    override fun refreshMentions(text: String, caret: Int) = viewModel.updateMentionMenuState(text = text, caret = caret)
                },
            )
        },
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 25.dp)
            .testTag(LocalComposerTags.current.field)
            .focusRequester(inputFocusRequester)
            .onFocusChanged { inputFocusedState.value = it.isFocused }
            .onKeyEvent { event ->
                handleComposerKey(event, slashOpen, filteredSlashCommands, mentionOpen, sendOnEnter, viewModel, text, inputFieldValueState, returnSend)
            },
        // Each paragraph of the draft reads in its own direction (an English prompt in an Arabic UI).
        textStyle = composerTextStyle(chatInputFontScale).withContentDirection(),
        cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
        maxLines = 6,
        // Multi-line soft keyboards only offer Send (and call onSend) when asked for it.
        keyboardOptions = KeyboardOptions(imeAction = if (sendOnEnter) ImeAction.Send else ImeAction.Default),
        keyboardActions = KeyboardActions(onSend = { returnSend() }),
        interactionSource = interactions,
        decorationBox = { inner ->
            ComposerFieldDecoration(
                value = text,
                innerTextField = inner,
                interactionSource = interactions,
                enabled = true,
                placeholder = { ComposerPlaceholder(chatInputFontScale) },
            )
        },
    )
}

@Composable
private fun ComposerPlaceholder(fontScale: Float) {
    val context = LocalContext.current
    // Reduce-motion swaps the hint without the fade, as iOS does.
    val fade = SenkoMotion.spec<Float>(SenkoMotion.STANDARD, reduceMotion = animationsDisabled(context))
    Crossfade(targetState = stringResource(R.string.home_ask_senko), animationSpec = fade, label = "composerPlaceholder") { hint ->
        // style: exception (Chat content: the composer and the controls built into it)
        Text(hint, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 16.5.sp * fontScale, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

private fun composerKey(key: Key): ComposerKey = when (key) {
    Key.Tab -> ComposerKey.TAB
    Key.DirectionUp -> ComposerKey.UP
    Key.DirectionDown -> ComposerKey.DOWN
    Key.Enter -> ComposerKey.ENTER
    Key.Escape -> ComposerKey.ESCAPE
    else -> ComposerKey.OTHER
}

private fun handleComposerKey(
    event: KeyEvent,
    slashOpen: Boolean,
    slashRows: List<SlashCommand>,
    mentionOpen: Boolean,
    sendOnEnter: Boolean,
    viewModel: ChatViewModel,
    text: String,
    fieldState: MutableState<TextFieldValue>,
    returnSend: () -> Boolean,
): Boolean {
    fun show(value: String, caret: Int) {
        viewModel.setInputText(value)
        fieldState.value = TextFieldValue(text = value, selection = TextRange(caret))
    }
    fun run(route: KeyRoute): Boolean = when (route) {
        KeyRoute.CompleteSlash -> {
            // "/<name> " for a Skill: the caret goes to the end, where its arguments are typed.
            val filled = viewModel.executeSlashCommand(slashRows.first(), text)
            show(filled, filled.length)
            true
        }
        KeyRoute.MentionUp -> { viewModel.mentionMenuUp(); true }
        KeyRoute.MentionDown -> { viewModel.mentionMenuDown(); true }
        KeyRoute.DismissMention -> { viewModel.dismissMentionMenu(); true }
        is KeyRoute.CommitMention -> {
            val current = fieldState.value
            val result = viewModel.executeSelectedMention(currentText = current.text, currentCaret = current.selection.end)
            if (result != null) {
                show(result.first, result.second)
                true
            } else run(route.otherwise)
        }
        KeyRoute.ReturnSend -> returnSend()
        KeyRoute.Consume -> true
        KeyRoute.Unhandled -> false
    }
    val route = ComposerKeys.route(
        key = composerKey(event.key),
        keyDown = event.type == KeyEventType.KeyDown,
        shift = event.isShiftPressed,
        slashOpen = slashOpen,
        hasSlashRow = slashRows.isNotEmpty(),
        mentionOpen = mentionOpen,
        sendOnEnter = sendOnEnter,
    )
    return run(route)
}

// ─── Attachment strip ──────────────────────────────────────────────────────────────────────────

/** The pending attachments above the field: tap to preview, the badge removes. */
@Composable
internal fun ChatComposerAttachmentStrip(
    onPreviewAttachment: (FileItem) -> Unit,
    viewModel: ChatViewModel,
    webAppSheetTargetState: MutableState<InputAttachment?>,
    previewImageGalleryState: MutableState<Pair<List<ImageGalleryItem>, Int>?>,
) {
    val context = LocalContext.current
    val notes = LocalSenkoPassingNotes.current
    val attachments by viewModel.attachments.collectAsState()
    if (attachments.isEmpty()) return
    LazyRow(
        modifier = Modifier.fillMaxWidth().padding(horizontal = ComposerMetrics.gutter),
        // Each tile already keeps room for its spilling remove badge.
        horizontalArrangement = Arrangement.spacedBy(0.dp),
    ) {
        items(attachments, key = { it.id }) { attachment ->
            Box {
                AttachmentChip(
                    attachment = attachment,
                    onRemove = { viewModel.removeAttachment(attachment.id) },
                    // Off until the "Add to Home Screen" web-app flow ships.
                    onLongClick = null,
                    onClick = { openChip(attachment, attachments, context, notes, onPreviewAttachment, previewImageGalleryState) },
                )
            }
        }
    }
    Spacer(Modifier.height(ComposerMetrics.tilesGap))
}

private fun openChip(
    chip: InputAttachment,
    all: List<InputAttachment>,
    context: android.content.Context,
    notes: SenkoPassingNoteState,
    onPreviewAttachment: (FileItem) -> Unit,
    gallery: MutableState<Pair<List<ImageGalleryItem>, Int>?>,
) {
    val file = if (chip.uri.scheme == "file") chip.uri.path?.let { java.io.File(it) } else null
    when (DraftIntake.chipOpen(chip.isImage, chip.uri.scheme, file?.exists() == true)) {
        DraftIntake.ChipOpen.GALLERY -> {
            val (images, start) = DraftIntake.chipGallery(all, { it.isImage }, { it.id }, chip.id)
            gallery.value = images.map { ImageGalleryItem(model = it.uri, caption = it.fileName) } to start
        }
        DraftIntake.ChipOpen.FILE_PREVIEW -> onPreviewAttachment(file!!.asPreviewItem(chip.fileName))
        DraftIntake.ChipOpen.SYSTEM_VIEWER -> {
            val view = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(chip.uri, chip.mimeType)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            try {
                context.startActivity(view)
            } catch (_: android.content.ActivityNotFoundException) {
                notes.show(context.getString(R.string.chat_attachment_open_no_app), Icons.Outlined.ErrorOutline)
            }
        }
    }
}

/** A host file as the file preview screen takes it. */
internal fun java.io.File.asPreviewItem(name: String): FileItem =
    FileItem(file = this, name = name, isDirectory = false, isSymlink = false, size = length(), modifiedMs = lastModified())

// ─── Popups ────────────────────────────────────────────────────────────────────────────────────

/** Centres a popup over its anchor, [gapPx] above it (see [PickerGeometry.place]). */
private class AboveAnchor(private val gapPx: Int) : PopupPositionProvider {
    override fun calculatePosition(anchorBounds: IntRect, windowSize: IntSize, layoutDirection: LayoutDirection, popupContentSize: IntSize): IntOffset {
        val (x, y) = PickerGeometry.place(anchorBounds.left, anchorBounds.top, anchorBounds.right, windowSize.width, popupContentSize.width, popupContentSize.height, gapPx)
        return IntOffset(x, y)
    }
}

/**
 * Non-focusable so the field keeps the keyboard, and not dismissed by outside taps (a caret move
 * would count as one); the list's tap-spy and Back close it instead.
 */
private val pickerPopupProperties = PopupProperties(focusable = false, dismissOnBackPress = true, dismissOnClickOutside = false)

/** A popup is its own window: it matches the composer's measured width, or the window's until measured. */
@Composable
private fun Modifier.composerWidth(widthPx: Int): Modifier =
    if (widthPx > 0) this.width(with(LocalDensity.current) { widthPx.toDp() }) else this.fillMaxWidth()

/** The pickers' band height (see [PickerGeometry.bandHeightDp]), from this row's text and padding. */
@Composable
internal fun pickerBandHeight(titleSp: TextUnit = SenkoType.Base.body.fontSize, subtitleSp: TextUnit = SenkoType.Base.footnote.fontSize,
    verticalPadding: Dp = SenkoSpace.s10, iconSize: Dp = SenkoIconSize.control): Dp {
    val density = LocalDensity.current
    if (density.fontScale <= 1f) return PickerGeometry.DEFAULT_BAND_DP.dp
    return with(density) {
        PickerGeometry.bandHeightDp(density.fontScale, titleSp.toDp().value, subtitleSp.toDp().value, verticalPadding.value, iconSize.value).dp
    }
}

/** The pickers' scroll thumb: `secondary`, faint (it was a grey at a third). */
private const val ScrollThumbAlpha = 0.33f

/** A thin thumb on the right edge of a lazy list that overflows (iOS .scrollIndicators(.visible)). */
private fun Modifier.scrollThumb(state: LazyListState, color: Color, width: Dp = 3.dp): Modifier = drawWithContent {
    drawContent()
    val info = state.layoutInfo
    val visible = info.visibleItemsInfo.map { PickerGeometry.Item(it.index, it.offset, it.size) }
    val (top, height) = PickerGeometry.thumb(info.totalItemsCount, visible, size.height) ?: return@drawWithContent
    val w = width.toPx()
    // On the end edge, like a system scrollbar.
    inReadingDirection { drawRoundRect(color = color, topLeft = Offset(size.width - w - 1f, top), size = Size(w, height), cornerRadius = CornerRadius(w / 2, w / 2)) }
}

/** The @-mention picker: workspace files matching the token at the caret. */
@Composable
internal fun ChatMentionPickerPopup(
    composerWidthPx: Int,
    inputFieldValueState: MutableState<TextFieldValue>,
    viewModel: ChatViewModel,
) {
    val scanning by viewModel.isMentionScanning.collectAsState()
    val entries by viewModel.mentionEntries.collectAsState()
    val selected by viewModel.mentionSelectedIndex.collectAsState()
    Popup(
        popupPositionProvider = remember { AboveAnchor(PickerGeometry.MENTION_GAP_PX) },
        onDismissRequest = { viewModel.dismissMentionMenu() },
        properties = pickerPopupProperties,
    ) {
        Column(
            modifier = Modifier
                .composerWidth(composerWidthPx)
                .padding(horizontal = 12.dp)
                .shadow(elevation = SenkoElevation.popup, shape = RoundedCornerShape(SenkoRadius.lg))
                .background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(SenkoRadius.lg))
                .border(SenkoBorder.hairline, ChatColors.toolBorder, RoundedCornerShape(SenkoRadius.lg)),
        ) {
            if (entries.isEmpty()) {
                MentionEmptyRow(scanning)
                return@Column
            }
            val list = rememberLazyListState()
            // Keep the arrowed-to row on screen (SwiftUI's List does this for iOS).
            LaunchedEffect(selected, entries.size) {
                SlashRows.mentionScrollTarget(selected, entries.size)?.let { list.animateScrollToItem(it) }
            }
            LazyColumn(
                state = list,
                modifier = Modifier
                    .fillMaxWidth()
                    .height(pickerBandHeight(titleSp = SenkoType.Base.footnote.fontSize, subtitleSp = SenkoType.Base.micro.fontSize,
                        verticalPadding = SenkoSpace.s8, iconSize = SenkoIconSize.inline))
                    .scrollThumb(list, ChatColors.secondaryText.copy(alpha = ScrollThumbAlpha)),
            ) {
                itemsIndexed(entries, key = { _, e -> e.linuxPath }) { i, entry ->
                    MentionRow(entry, highlighted = i == selected) {
                        val current = inputFieldValueState.value
                        val (filled, caret) = viewModel.selectMention(entry, currentText = current.text, currentCaret = current.selection.end)
                        viewModel.setInputText(filled)
                        inputFieldValueState.value = TextFieldValue(text = filled, selection = TextRange(caret))
                    }
                }
            }
        }
    }
}

@Composable
private fun MentionEmptyRow(scanning: Boolean) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        if (scanning) {
            SenkoSpinner(size = SenkoControl.Spinner.small, color = ChatColors.secondaryText)
            Spacer(Modifier.width(8.dp))
        }
        Text(stringResource(if (scanning) R.string.mention_scanning else R.string.mention_no_match), style = SenkoType.footnote, color = ChatColors.secondaryText)
    }
}

/** One file in the @-mention picker: glyph, name over path, and the bucket it lives in. */
@Composable
private fun MentionRow(entry: com.usesenko.app.data.FileMentionIndex.Entry, highlighted: Boolean, onPick: () -> Unit) {
    val fill = if (highlighted) MaterialTheme.colorScheme.primary.copy(alpha = 0.12f) else Color.Transparent
    Row(
        Modifier
            .fillMaxWidth()
            .background(fill)
            .clickable(onClick = onPick)
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // One glyph for every entry.
        Icon(Icons.Default.Description, null, Modifier.size(SenkoIconSize.inline), ChatColors.secondaryText)
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            MentionLine(entry.basename, SenkoType.emphasis(SenkoType.footnote), ChatColors.primaryText)
            MentionLine(entry.displayPath, SenkoType.micro, ChatColors.secondaryText)
        }
        Spacer(Modifier.width(6.dp))
        BucketCapsule(entry.mountName ?: entry.scope.displayLabel)
    }
}

/** A mention row's line of text: never wraps, ellipsised at the end. */
@Composable
private fun MentionLine(text: String, style: TextStyle, color: Color) {
    Text(text, color = color, style = style, overflow = TextOverflow.Ellipsis, maxLines = 1)
}

/** The bucket an entry lives in (its mount, else its scope), as a small capsule. */
@Composable
private fun BucketCapsule(label: String) {
    val capsule = Modifier
        .background(ChatColors.toolCapsuleBg, RoundedCornerShape(SenkoRadius.sm))
        .padding(horizontal = SenkoSpace.s6, vertical = SenkoSpace.s2)
    Text(label, capsule, ChatColors.secondaryText, style = SenkoType.micro)
}

@Composable
@ReadOnlyComposable
private fun SlashTint.color(): Color = when (this) {
    SlashTint.PRIMARY_TEXT -> ChatColors.primaryText
    SlashTint.SECONDARY_TEXT -> ChatColors.secondaryText
    SlashTint.ACCENT -> ChatColors.sendButton
    SlashTint.ACCENT_DIM -> ChatColors.sendButton.copy(alpha = 0.7f)
}

/** The "/" menu: built-in commands, then installed Skills, in a fixed four-row band that scrolls. */
@Composable
internal fun ChatSlashPickerPopup(
    composerWidthPx: Int,
    filteredSlashCommands: List<SlashCommand>,
    inputFocusRequester: FocusRequester,
    thinkingSupported: Boolean,
    viewModel: ChatViewModel,
) {
    val keyboard = LocalSoftwareKeyboardController.current
    val memoryOn by viewModel.memoryEnabled.collectAsState()
    val thinking by viewModel.thinkingLevel.collectAsState()
    Popup(
        popupPositionProvider = remember { AboveAnchor(PickerGeometry.SLASH_GAP_PX) },
        onDismissRequest = { viewModel.setInputText(viewModel.dismissSlashMenu(viewModel.inputText.value)) },
        properties = pickerPopupProperties,
    ) {
        val list = rememberLazyListState()
        Box(
            modifier = Modifier
                .composerWidth(composerWidthPx)
                .padding(horizontal = 12.dp)
                .shadow(elevation = SenkoElevation.raised, shape = RoundedCornerShape(SenkoRadius.lg))
                .background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(SenkoRadius.lg))
                .border(SenkoBorder.hairline, ChatColors.toolBorder, RoundedCornerShape(SenkoRadius.lg)),
        ) {
            LazyColumn(state = list, modifier = Modifier.fillMaxWidth().height(pickerBandHeight()).scrollThumb(list, ChatColors.secondaryText.copy(alpha = ScrollThumbAlpha))) {
                itemsIndexed(filteredSlashCommands, key = { _, c -> c.id }) { index, cmd ->
                    val style = SlashRows.style(
                        id = cmd.id, title = cmd.title, isSkill = cmd.isSkill,
                        previousIsSkill = filteredSlashCommands.getOrNull(index - 1)?.isSkill,
                        thinkingOn = thinking.isEnabled, thinkingSupported = thinkingSupported, memoryOn = memoryOn,
                    )
                    if (style.dividerAbove) {
                        HorizontalDivider(thickness = 0.5.dp, color = ChatColors.toolBorder, modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp))
                    }
                    val onTap: (() -> Unit)? = when (val tap = style.tap) {
                        is SlashTap.Execute -> ({
                            // The live text: an action command keeps the user's body text.
                            viewModel.setInputText(viewModel.executeSlashCommand(cmd, viewModel.inputText.value))
                            if (tap.focus) {
                                try { inputFocusRequester.requestFocus() } catch (_: IllegalStateException) {}
                                keyboard?.show()
                            }
                        })
                        is SlashTap.SetThinking -> ({ viewModel.setThinkingLevel(tap.level) })
                        SlashTap.Inert -> null
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .let { if (onTap != null) it.clickable(onClick = onTap) else it }
                            .heightIn(min = 56.dp)
                            .padding(horizontal = 16.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(imageVector = cmd.icon, contentDescription = null, tint = style.icon.color(), modifier = Modifier.size(SenkoIconSize.control))
                        Spacer(Modifier.width(10.dp))
                        Column(Modifier.weight(1f)) {
                            Text(style.label, style = SenkoType.emphasis(SenkoType.body), color = style.title.color(), maxLines = 1, overflow = TextOverflow.Ellipsis)
                            // One line: long Skill descriptions would break the four-row band.
                            Text(cmd.subtitle, style = SenkoType.footnote, color = style.subtitle.color(), maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        when (style.trailing) {
                            SlashTrailing.MEMORY_ON, SlashTrailing.MEMORY_OFF -> {
                                val on = style.trailing == SlashTrailing.MEMORY_ON
                                Icon(
                                    imageVector = if (on) Icons.Default.CheckCircle else Icons.Default.Block,
                                    contentDescription = null,
                                    tint = if (on) ChatColors.sendButton else ChatColors.secondaryText,
                                    modifier = Modifier.size(SenkoIconSize.control),
                                )
                            }
                            SlashTrailing.THINKING_PICKER -> ThinkingLevelPicker(
                                current = thinking,
                                availableLevels = viewModel.availableThinkingLevels,
                                onSelect = { viewModel.setThinkingLevel(it) },
                            )
                            SlashTrailing.NONE -> Unit
                        }
                    }
                }
            }
        }
    }
}
