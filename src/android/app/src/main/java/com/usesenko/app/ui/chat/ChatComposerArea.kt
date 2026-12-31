package com.usesenko.app.ui.chat

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.verticalDrag
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.speech.SpeechRecognitionManager
import com.usesenko.app.speech.correction.VoiceCorrection
import com.usesenko.app.ui.chat.screen.ChatRows
import com.usesenko.app.ui.chat.screen.ComposerEdit
import com.usesenko.app.ui.chat.screen.SwipeEnd
import com.usesenko.app.ui.chat.screen.SwipeToSendTracker
import com.usesenko.app.ui.chat.screen.VoiceRules
import com.usesenko.app.ui.chat.voice.InlineVoiceInputPanel
import com.usesenko.app.ui.chat.voice.VoiceModePrefs
import com.usesenko.app.ui.components.senkoComposerEntrance
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.rememberSenkoHaptics

/** Everything the composer needs from the screen around it. */
internal class ComposerHooks(
    val performSendOrEnqueue: (String) -> Unit,
    val noteSendForInputModePref: () -> Unit,
    val releaseComposerAfterSend: () -> Unit,
    val ensureMicPermission: suspend () -> Boolean,
    val pickers: ChatPickers,
)

/** How far up a swipe travels before letting go sends. */
private val SWIPE_TO_SEND_TRIGGER = 120.dp
/** How far above the finger the send arrow floats. */
private val SWIPE_TO_SEND_HOVER = 60.dp

/**
 * The composer at the bottom of the chat (iOS: a floating rounded card with the field and a row of
 * buttons): the slash and mention popups above it, folded-paste chips, attachment tiles, the field
 * (or the voice panel / a live waveform), the button row, and swipe-up-to-send over all of it.
 */
@Composable
internal fun ChatComposerArea(
    sessionId: String,
    viewModel: ChatViewModel,
    providerRepository: ProviderRepository,
    ui: ChatScreenUi,
    scroll: ChatScrollController,
    hooks: ComposerHooks,
    onPreviewAttachment: (com.usesenko.app.ui.sandbox.FileItem) -> Unit,
    coroutineScope: kotlinx.coroutines.CoroutineScope,
) {
    val streaming by viewModel.isStreaming.collectAsState()
    Column(
        modifier = Modifier
            .fillMaxWidth()
            // The conversation's cap and centring, so the composer lines up with the messages.
            .wrapContentWidth(Alignment.CenterHorizontally)
            .widthIn(max = CHAT_MAX_CONTENT_WIDTH)
            // Measured after the cap: the popups copy this width (a popup's fillMaxWidth is its window's).
            .onGloballyPositioned { ui.composerWidthPx = it.size.width }
            .navigationBarsPadding()
            .padding(horizontal = 12.dp)
            .padding(top = 2.dp, bottom = 8.dp),
    ) {
        val slashOpen by viewModel.showSlashMenu.collectAsState()
        val slashFilter by viewModel.slashFilter.collectAsState()
        val memoryOn by viewModel.memoryEnabled.collectAsState()
        val thinking by viewModel.thinkingLevel.collectAsState()
        val slashRows = remember(slashOpen, slashFilter, memoryOn, thinking) { viewModel.filteredSlashCommands() }
        if (slashOpen && slashRows.isNotEmpty()) {
            ChatSlashPickerPopup(
                composerWidthPx = ui.composerWidthPx,
                filteredSlashCommands = slashRows,
                inputFocusRequester = ui.focusRequester,
                thinkingSupported = viewModel.currentModelSupportsReasoning,
                viewModel = viewModel,
            )
        }
        val mentionOpen by viewModel.showMentionMenu.collectAsState()
        if (mentionOpen) ChatMentionPickerPopup(composerWidthPx = ui.composerWidthPx, inputFieldValueState = ui.field, viewModel = viewModel)

        var swipeProgress by remember { mutableStateOf(0f) }
        var swipeAt by remember { mutableStateOf(Offset.Zero) }
        val density = LocalDensity.current
        val triggerPx = with(density) { SWIPE_TO_SEND_TRIGGER.toPx() }
        val hoverPx = with(density) { SWIPE_TO_SEND_HOVER.toPx() }
        val arrowHalfPx = with(density) { 17.dp.toPx() }
        val haptics = rememberSenkoHaptics()
        val keyboard = LocalSoftwareKeyboardController.current
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .senkoComposerEntrance(sessionId, enabled = true)
                .pointerInput(Unit) {
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        val tracker = SwipeToSendTracker(viewConfiguration.touchSlop, triggerPx)
                        verticalDrag(down.id) { change ->
                            val delta = change.positionChange()
                            // Below the slop, or more sideways than up, the field and the list keep the events.
                            if (!tracker.onDelta(delta.x, delta.y, viewModel.inputText.value.isNotBlank()) { haptics.thresholdCrossed() }) return@verticalDrag
                            change.consume()
                            if (tracker.progress > 0f) swipeAt = change.position
                            swipeProgress = tracker.progress
                        }
                        val text = viewModel.inputText.value
                        when (tracker.finish(hasText = text.isNotBlank(), inputFocused = ui.inputFocused.value)) {
                            SwipeEnd.SEND -> hooks.performSendOrEnqueue(text)
                            SwipeEnd.FOCUS -> {
                                ui.focusRequester.requestFocus()
                                keyboard?.show()
                            }
                            SwipeEnd.NONE -> Unit
                        }
                        swipeProgress = 0f
                    }
                },
        ) {
            ComposerCard(sessionId, viewModel, providerRepository, ui, scroll, hooks, onPreviewAttachment, coroutineScope, streaming, slashRows)
        }
        SwipeToSendHint(
            progress = swipeProgress,
            armFraction = SwipeToSendTracker.ARM_FRACTION,
            location = swipeAt,
            hoverAbovePx = hoverPx,
            arrowHalfPx = arrowHalfPx,
            // Mid-stream the swipe queues the message, like the send circle.
            isEnqueue = streaming,
        )
    }
}

@Composable
private fun ComposerCard(
    sessionId: String,
    viewModel: ChatViewModel,
    providerRepository: ProviderRepository,
    ui: ChatScreenUi,
    scroll: ChatScrollController,
    hooks: ComposerHooks,
    onPreviewAttachment: (com.usesenko.app.ui.sandbox.FileItem) -> Unit,
    coroutineScope: kotlinx.coroutines.CoroutineScope,
    streaming: Boolean,
    slashRows: List<SlashCommand>,
) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val attachments by viewModel.attachments.collectAsState()
    val pasted by viewModel.pastedTexts.collectAsState()
    val text by viewModel.inputText.collectAsState()
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .composerSurface()
            .padding(top = if (attachments.isNotEmpty()) ComposerMetrics.topInsetWithTiles else ComposerMetrics.topInset),
    ) {
        if (pasted.isNotEmpty()) {
            LazyRow(Modifier.fillMaxWidth().padding(horizontal = ComposerMetrics.gutter), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(pasted, key = { it.id }) { chip ->
                    PastedTextChip(pasted = chip, onRemove = {
                        // The marker leaves the field in the same edit that drops the stash entry.
                        ComposerEdit.withoutMarker(ui.field.value.text, chip.placeholder)?.let { cut ->
                            ui.field.value = cut
                            viewModel.setInputText(cut.text)
                        }
                        viewModel.removePastedText(chip.id)
                    })
                }
            }
        }
        ChatComposerAttachmentStrip(
            onPreviewAttachment = onPreviewAttachment,
            viewModel = viewModel,
            webAppSheetTargetState = ui.webAppTarget,
            previewImageGalleryState = ui.imageGallery,
        )
        val recognizer by SpeechRecognitionManager.state.collectAsState()
        val field: @Composable () -> Unit = {
            ChatComposerTextField(
                chatInputFontScale = rememberChatInputFontScale(),
                coroutineScope = coroutineScope,
                filteredSlashCommands = slashRows,
                inputFocusRequester = ui.focusRequester,
                inputFocusedState = ui.inputFocused,
                lastSendTimeMsState = ui.lastSendMs,
                noteSendForInputModePref = hooks.noteSendForInputModePref,
                releaseComposerAfterSend = hooks.releaseComposerAfterSend,
                tracedScrollToItem = { source, index, offset -> scroll.scrollTo(source, index, offset) },
                userScrolledAwayState = scroll.away,
                viewModel = viewModel,
                inputFieldValueState = ui.field,
            )
        }
        val buttons: @Composable (ComposerButtonPart) -> Unit = { part ->
            ChatComposerButtonRow(
                cameraPermissionLauncher = hooks.pickers.cameraPermission,
                filePickerLauncher = hooks.pickers.files,
                launchCamera = hooks.pickers.launchCamera,
                mediaPickerLauncher = hooks.pickers.media,
                performSendOrEnqueue = hooks.performSendOrEnqueue,
                sessionId = sessionId,
                showAttachMenuState = ui.attachMenu,
                showChatMenuState = ui.chatMenu,
                viewModel = viewModel,
                voiceUsedSinceClearState = ui.voiceUsed,
                part = part,
            )
        }
        // One row in a short embedding (the editor's Ask Senko sheet in a landscape phone): "+", the field, mic and Send.
        val inline = LocalComposerInline.current && !VoiceModePrefs.isVoiceActive && !VoiceRules.waveformShown(recognizer)
        if (inline) Row(Modifier.fillMaxWidth().padding(horizontal = ComposerMetrics.gutter, vertical = ComposerMetrics.inlineVerticalPadding),
            verticalAlignment = Alignment.CenterVertically) {
            buttons(ComposerButtonPart.LEADING)
            Box(Modifier.weight(1f)) { field() }
            buttons(ComposerButtonPart.TRAILING)
        } else when {
            // The inline voice panel replaces the field (iOS inputFieldOrWaveform → InlineVoiceInputView).
            VoiceModePrefs.isVoiceActive -> key(sessionId) {
                val error by viewModel.error.collectAsState()
                val messages by viewModel.uiMessages.collectAsState()
                val browserShown by viewModel.showBrowserSheet.collectAsState()
                // The browser's own Ask panel is over the page, so its composer is not covered.
                val inBrowser = LocalCardBrowserOpener.current != null
                InlineVoiceInputPanel(
                    covered = browserShown && !inBrowser,
                    isCovered = { viewModel.showBrowserSheet.value && !inBrowser },
                    providerRepository = providerRepository,
                    inputText = text,
                    onInputTextChange = {
                        viewModel.setInputText(it)
                        viewModel.updateSlashMenuState(it)
                    },
                    ensureMicPermission = hooks.ensureMicPermission,
                    assistantBusy = streaming,
                    assistantError = ChatRows.voiceError(error, messages),
                    onConversationSend = { viewModel.sendSpoken(it, browserCovers = viewModel.showBrowserSheet.value && !inBrowser, hooks.performSendOrEnqueue) },
                    // Correction grounding reads the full history, not the loaded window.
                    conversationContextProvider = { VoiceCorrection.buildConversationContext(context, viewModel.messages.value) },
                )
            }
            // A capture started outside the panel: its waveform and partial text until it is done.
            VoiceRules.waveformShown(recognizer) -> RecordingWaveform()
            else -> field()
        }
        if (!inline) buttons(ComposerButtonPart.ALL)
    }
}

@Composable
private fun RecordingWaveform() {
    val levels by SpeechRecognitionManager.audioLevels.collectAsState()
    val partial by SpeechRecognitionManager.recognizedText.collectAsState()
    Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp)) {
        // style: exception (Chat content: the composer and the controls built into it)
        AudioWaveformView(levels = levels, barColor = Color.Red.copy(alpha = 0.75f), heightDp = 28)
        if (partial.isNotBlank()) {
            Spacer(Modifier.height(6.dp))
            // style: exception (Chat content: the composer and the controls built into it)
            Text(text = partial, fontSize = 14.sp, color = ChatColors.secondaryText, maxLines = 2)
        }
    }
}
