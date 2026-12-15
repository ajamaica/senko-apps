package com.usesenko.app.ui.voice

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.*
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.AbsoluteRoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import kotlinx.coroutines.launch
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.AbsoluteAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import java.util.Locale
import com.usesenko.app.ui.chat.ComposerMetrics
import com.usesenko.app.ui.chat.ComposerSendButton
import com.usesenko.app.ui.chat.ComposerSendState
import com.usesenko.app.ui.chat.composerSurface
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoSegmented
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.speech.RecognitionState
import com.usesenko.app.ui.theme.SenkoIconSize

private fun bubbleShape(side: Int) = if (side == SIDE_A)
    // style: exception (Chat content: a transcript bubble's 6 dp tail corner, the message shape it had)
    RoundedCornerShape(topStart = SenkoRadius.xl, topEnd = SenkoRadius.xl, bottomStart = SenkoRadius.xl, bottomEnd = 6.dp)
else
    // style: exception (Chat content: a transcript bubble's 6 dp tail corner, the message shape it had)
    RoundedCornerShape(topStart = SenkoRadius.xl, topEnd = SenkoRadius.xl, bottomStart = 6.dp, bottomEnd = SenkoRadius.xl)

// Translate keeps physical speaker positions even in right-to-left app locales. The tail is the same 6 dp message
// corner as the transcript bubbles (Chat content).
private fun translateBubbleShape(side: Int) = AbsoluteRoundedCornerShape(
    topLeft = SenkoRadius.xl, topRight = SenkoRadius.xl,
    bottomLeft = if (side == SIDE_A) SenkoRadius.xl else 6.dp,
    bottomRight = if (side == SIDE_A) 6.dp else SenkoRadius.xl,
)

/** Keeps the newest turn in view as turns arrive or finish translating. */
@Composable
private fun rememberFollowingList(turns: List<VoiceTurn>, extra: Int = 0) = rememberLazyListState().also { state ->
    val last = turns.lastOrNull()
    LaunchedEffect(turns.size, last?.state, last?.translatedText, extra) {
        val count = turns.size + extra
        if (count > 0) state.animateScrollToItem(count - 1)
    }
}

// -- Translate --

/** Presentation labels only; the model continues to receive the full language tag. */
internal data class TranslateLanguageLabel(val title: String, val detail: String?) {
    companion object {
        fun forTag(tag: String, display: Locale = Locale.getDefault()): TranslateLanguageLabel {
            val locale = Locale.forLanguageTag(tag)
            val title = locale.getDisplayLanguage(display).ifBlank { tag }
                .replaceFirstChar { it.titlecase(display) }
            val detail = listOf(locale.getDisplayScript(display), locale.getDisplayCountry(display))
                .filter { it.isNotBlank() }.joinToString(", ").ifBlank { null }
            return TranslateLanguageLabel(title, detail)
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun VoiceTranslateTab(
    model: VoiceWorkspaceModel, languages: List<String>, label: (String) -> String,
    recognition: RecognitionState, onMic: () -> Unit, onTypingChanged: (Boolean) -> Unit, messages: @Composable () -> Unit,
) {
    var editingSide by remember { mutableStateOf<Int?>(null) }
    LaunchedEffect(editingSide) { onTypingChanged(editingSide != null) }
    DisposableEffect(Unit) { onDispose { onTypingChanged(false) } }
    val drafts = remember { mutableStateMapOf<String, String>() }
    var picking by remember { mutableStateOf<Int?>(null) }
    val focus = remember { FocusRequester() }
    val focusManager = androidx.compose.ui.platform.LocalFocusManager.current
    val dismissTyping = { editingSide = null; focusManager.clearFocus() }
    BackHandler(enabled = editingSide != null) { dismissTyping() }
    val live = model.liveTranscript.takeIf { model.running && it.isNotBlank() }
    val active = model.running || model.busy || model.speaking
    val configuration = LocalConfiguration.current
    // Turns, language bubbles and the mic all scroll together; only the keyboard editor is pinned.
    val scrollControls = editingSide == null
    val listState = rememberFollowingList(model.turns, extra = if (scrollControls) 2 else 0)
    val language: (Int) -> String = { if (it == SIDE_A) model.firstLanguage else model.secondLanguage }
    val fullLabel: (String) -> String = { Locale.forLanguageTag(it).getDisplayName(Locale.getDefault()).ifBlank { label(it) } }
    val draft = editingSide?.let { drafts[language(it)] }.orEmpty()
    val submit = {
        val text = draft.trim()
        val side = editingSide
        if (text.isNotEmpty() && side != null && !model.busy) {
            drafts[language(side)] = ""; editingSide = null; focusManager.clearFocus(); model.submitTyped(side, text)
        }
    }
    val bubbles: @Composable () -> Unit = {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            for (side in listOf(SIDE_A, SIDE_B)) {
                val tag = language(side)
                val name = TranslateLanguageLabel.forTag(tag)
                val chooseLabel = stringResource(R.string.voice_choose_language) + ": " + fullLabel(tag)
                val listenLabel = stringResource(R.string.voice_listen_in, fullLabel(tag))
                val typeLabel = stringResource(R.string.voice_type_in, fullLabel(tag))
                Box(Modifier.fillMaxWidth(), contentAlignment = if (side == SIDE_A) AbsoluteAlignment.CenterRight else AbsoluteAlignment.CenterLeft) {
                    Column(Modifier.fillMaxWidth(0.78f)
                        .clip(translateBubbleShape(side)).background(VoiceColors.bubble)
                        .border(SenkoBorder.regular, if (model.speaker == side) MaterialTheme.colorScheme.onSurfaceVariant else Color.Transparent, translateBubbleShape(side))
                        .clickable(enabled = !active, role = Role.RadioButton) { model.selectSpeaker(side) }
                        .semantics { selected = model.speaker == side; contentDescription = listenLabel }
                        .testTag("voice.speaker.$side").padding(16.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Row(Modifier.heightIn(min = 48.dp).clip(CircleShape).border(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant, CircleShape).clickable(role = Role.Button) { picking = side }.padding(horizontal = 12.dp)
                                .semantics { contentDescription = chooseLabel }.testTag("voice.language.$side"), verticalAlignment = Alignment.CenterVertically) {
                                Column {
                                    Text(name.title, style = MaterialTheme.typography.titleMedium, color = VoiceColors.text)
                                    name.detail?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = VoiceColors.secondary) }
                                }
                                Icon(Icons.Outlined.ExpandMore, null, Modifier.size(SenkoIconSize.inline), tint = VoiceColors.secondary)
                            }
                            if (model.speaker == side) {
                                Spacer(Modifier.width(8.dp))
                                Icon(Icons.Outlined.Check, null, Modifier.size(SenkoIconSize.control).testTag("voice.speaker.selected.$side"), tint = VoiceColors.text)
                            }
                        }
                        Box(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button) {
                            model.pause(); model.selectSpeaker(side); editingSide = side
                        }.semantics { contentDescription = typeLabel }.testTag("voice.composer.$side"), contentAlignment = Alignment.CenterStart) {
                            Text(drafts[tag]?.takeIf { it.isNotEmpty() } ?: VoicePlaceholders.enterText(tag) ?: stringResource(R.string.voice_enter_text),
                                style = MaterialTheme.typography.titleMedium, maxLines = 2, color = VoiceColors.secondary)
                        }
                    }
                }
            }
        }
    }
    val controls: @Composable () -> Unit = {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            messages()
            val actionLabel = stringResource(if (active) R.string.media_pause else if (model.turns.isEmpty()) R.string.voice_start else R.string.resume_action)
            val listenHint = stringResource(R.string.voice_listen_in, fullLabel(language(model.speaker))) + ". " + stringResource(R.string.voice_translate_turns)
            val side = editingSide
            if (side != null) {
                val tag = language(side)
                val compact = configuration.screenHeightDp < 480 || configuration.fontScale >= 1.5f
                LaunchedEffect(side) { focus.requestFocus() }
                Column(Modifier.fillMaxWidth(0.88f).align(if (side == SIDE_A) AbsoluteAlignment.Right else AbsoluteAlignment.Left)
                    .clip(translateBubbleShape(side)).background(VoiceColors.bubble)
                    // Keep taps on the surface's empty space inside the composer.
                    .pointerInput(Unit) { detectTapGestures(onTap = { focus.requestFocus() }) }
                    .testTag("voice.composer.surface")) {
                    Row(Modifier.fillMaxWidth().padding(start = 14.dp, end = 8.dp, top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(fullLabel(tag), style = MaterialTheme.typography.bodySmall, color = VoiceColors.secondary,
                            modifier = Modifier.weight(1f).testTag("voice.composer.identity"))
                        com.usesenko.app.ui.components.SenkoCloseButton(dismissTyping)
                    }
                    BasicTextField(draft, { drafts[tag] = it },
                        Modifier.fillMaxWidth().focusRequester(focus).testTag("voice.input")
                            .semantics { contentDescription = fullLabel(tag) }
                            .padding(horizontal = ComposerMetrics.fieldHorizontalPadding)
                            .padding(top = if (compact) 8.dp else 14.dp, bottom = ComposerMetrics.fieldVerticalPadding),
                        textStyle = MaterialTheme.typography.bodyLarge.copy(color = VoiceColors.text),
                        cursorBrush = SolidColor(VoiceColors.accent),
                        minLines = if (compact) 1 else 2, maxLines = if (compact) 2 else 5,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                        keyboardActions = KeyboardActions(onSend = { submit() }),
                        decorationBox = { inner ->
                            if (draft.isEmpty()) Text(VoicePlaceholders.enterText(tag) ?: stringResource(R.string.voice_enter_text),
                                style = MaterialTheme.typography.bodyLarge, color = VoiceColors.secondary)
                            inner()
                        })
                    Row(Modifier.fillMaxWidth().padding(horizontal = ComposerMetrics.gutter)
                        .padding(bottom = ComposerMetrics.rowVerticalPadding),
                        horizontalArrangement = Arrangement.spacedBy(ComposerMetrics.buttonGap), verticalAlignment = Alignment.CenterVertically) {
                        Spacer(Modifier.weight(1f))
                        // style: exception (Chat content: the typing composer's mic, built from the chat composer's metrics beside its send button)
                        IconButton(onClick = { dismissTyping(); onMic() },
                            modifier = Modifier.size(ComposerMetrics.buttonSize)
                                .background(ChatColors.inputIconBg, CircleShape)
                                .border(SenkoBorder.hairline, ChatColors.inputIconBorder, CircleShape)
                                .testTag("voice.auto").semantics { contentDescription = "$actionLabel. $listenHint" }) {
                            Icon(Icons.Outlined.Mic, null, Modifier.size(SenkoIconSize.large), tint = ChatColors.secondaryText)
                        }
                        ComposerSendButton(
                            state = if (draft.isNotBlank() && !model.busy) ComposerSendState.SEND else ComposerSendState.SEND_DISABLED,
                            onSend = { submit() }, onStop = {}, sendLabel = stringResource(R.string.voice_send),
                            modifier = Modifier.testTag("voice.send").semantics { role = Role.Button },
                        )
                    }
                }
            } else {
                // style: exception (Camera and media overlays: Translate's record control, the same start and pause listening control as Voice's mic)
                FilledIconButton(onClick = onMic,
                    colors = IconButtonDefaults.filledIconButtonColors(containerColor = VoiceColors.accent, contentColor = MaterialTheme.colorScheme.onPrimary),
                    modifier = Modifier.size(64.dp).testTag("voice.auto")
                        .semantics { contentDescription = "$actionLabel. $listenHint" }) {
                    Icon(if (active) Icons.Outlined.Pause else Icons.Outlined.Mic, null, Modifier.size(SenkoIconSize.display))
                }
                Text(if (!active) stringResource(R.string.voice_translate_turns) else stringResource(when {
                    model.busy -> R.string.voice_translating
                    model.speaking -> R.string.voice_translate_speaking
                    model.running && recognition == RecognitionState.RECORDING -> R.string.voice_listening
                    else -> R.string.voice_translate_preparing
                }), style = MaterialTheme.typography.bodyMedium, color = VoiceColors.secondary, modifier = Modifier.testTag("voice.status"))
            }
        }
    }
    Box(Modifier.fillMaxSize()
        // Only unhandled taps dismiss; child controls keep their own gestures.
        .pointerInput(editingSide) { detectTapGestures(onTap = { dismissTyping() }) }, contentAlignment = Alignment.TopCenter) {
        Column(Modifier.widthIn(max = 760.dp).fillMaxSize()) {
            Box(Modifier.weight(1f).fillMaxWidth()) {
            LazyColumn(Modifier.fillMaxSize().testTag("voice.transcript"), state = listState,
                contentPadding = PaddingValues(vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                items(model.turns, key = { it.id }) { turn ->
                    Box(Modifier.padding(horizontal = 16.dp)) {
                        TranslationBubble(turn, fullLabel, onReplay = { dismissTyping(); model.replay(turn) }, onCopied = { model.note = it })
                    }
                }
                if (editingSide == null) item(key = "bubbles") {
                    Column(Modifier.padding(horizontal = 16.dp).padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        bubbles()
                        if (live != null) Text(live, style = MaterialTheme.typography.bodyLarge, maxLines = 2, color = VoiceColors.text,
                            modifier = Modifier.align(Alignment.CenterHorizontally))
                    }
                }
                if (scrollControls) item(key = "controls") { controls() }
            }
            // Everything scrolls; once the newest turn and the mic are off screen, a button jumps back.
            val scope = rememberCoroutineScope()
            val scrolledUp by remember { derivedStateOf { listState.canScrollForward } }
            val reduceMotion = LocalReduceMotion.current
            androidx.compose.animation.AnimatedVisibility(scrolledUp && editingSide == null,
                Modifier.align(Alignment.BottomEnd).padding(16.dp),
                enter = SenkoMotion.enter(reduceMotion) { androidx.compose.animation.scaleIn(SenkoMotion.tween(SenkoMotion.STANDARD)) },
                exit = SenkoMotion.exit(reduceMotion) { androidx.compose.animation.scaleOut(SenkoMotion.tween(SenkoMotion.STANDARD)) }) {
                val jumpLabel = stringResource(R.string.chat_scroll_to_bottom)
                SenkoCircleButton(Icons.Outlined.ArrowDownward, jumpLabel,
                    { scope.launch { listState.animateScrollToItem(listState.layoutInfo.totalItemsCount - 1) } },
                    Modifier.testTag("voice.scrollToBottom"))
            }
            }
            if (!scrollControls) controls()
        }
    }
    picking?.let { side ->
        VoiceLanguagePicker(language(side), languages, fullLabel,
            onPick = { model.setLanguage(side, it); picking = null }, onDismiss = { picking = null })
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun TranslationBubble(turn: VoiceTurn, label: (String) -> String, onReplay: () -> Unit, onCopied: (String) -> Unit) {
    val clipboard = LocalClipboardManager.current
    val copied = stringResource(R.string.voice_copied)
    Column(Modifier.fillMaxWidth(), horizontalAlignment = if (turn.side == SIDE_A) AbsoluteAlignment.Right else AbsoluteAlignment.Left) {
        Column(
            Modifier.widthIn(max = 420.dp).fillMaxWidth(0.82f).clip(translateBubbleShape(turn.side)).background(VoiceColors.bubble)
                .combinedClickable(
                    enabled = turn.state == TurnState.DONE,
                    onClickLabel = stringResource(R.string.voice_listen_again),
                    onClick = onReplay,
                    onLongClick = { clipboard.setText(AnnotatedString(turn.translatedText ?: turn.sourceText)); onCopied(copied) },
                )
                .padding(horizontal = 18.dp, vertical = 14.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            when (turn.state) {
                TurnState.TRANSLATING -> Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    SenkoSpinner(size = SenkoControl.Spinner.small)
                    Text(stringResource(R.string.voice_translating), style = MaterialTheme.typography.bodyMedium, color = VoiceColors.secondary)
                }
                TurnState.DONE -> Text(turn.translatedText.orEmpty(), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold, color = VoiceColors.text)
                TurnState.FAILED -> Text(stringResource(R.string.voice_translation_failed), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.error)
            }
            Text(turn.sourceText, style = MaterialTheme.typography.bodyMedium, color = VoiceColors.secondary)
        }
        Row(Modifier.padding(horizontal = 8.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(TranslateLanguageLabel.forTag(turn.targetLanguage ?: turn.sourceLanguage).title,
                modifier = Modifier.semantics { contentDescription = label(turn.targetLanguage ?: turn.sourceLanguage) },
                style = MaterialTheme.typography.bodySmall, color = VoiceColors.secondary)
            if (turn.usedFallback) Icon(Icons.Outlined.Cloud, stringResource(R.string.voice_translated_online), Modifier.size(SenkoIconSize.inline), tint = VoiceColors.faint)
        }
    }
}

// -- Senko --

@Composable
internal fun VoiceSenkoTab(model: VoiceWorkspaceModel) {
    val live = model.liveTranscript.takeIf { model.running && it.isNotBlank() }
    val listState = rememberFollowingList(model.turns, extra = if (live != null) 1 else 0)
    if (model.turns.isEmpty() && live == null) {
        SenkoPresence(model.running)
        return
    }
    LazyColumn(Modifier.fillMaxSize(), state = listState, contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        items(model.turns, key = { it.id }) { turn -> ChatBubble(turn) }
        if (live != null) item(key = "live") { ChatBubble(VoiceTurn(-1, SIDE_A, model.firstLanguage, null, live), Modifier.alpha(0.6f)) }
    }
}

@Composable
private fun ChatBubble(turn: VoiceTurn, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth(), contentAlignment = if (turn.side == SIDE_A) Alignment.CenterEnd else Alignment.CenterStart) {
        Box(
            Modifier.widthIn(max = 420.dp).fillMaxWidth(0.82f).wrapContentWidth(if (turn.side == SIDE_A) Alignment.End else Alignment.Start)
                .clip(bubbleShape(turn.side)).background(if (turn.side == SIDE_A) VoiceColors.raised else VoiceColors.bubble)
                .padding(horizontal = 18.dp, vertical = 12.dp),
        ) {
            if (turn.state == TurnState.TRANSLATING) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                SenkoSpinner(size = SenkoControl.Spinner.small)
                Text(stringResource(R.string.voice_thinking), style = MaterialTheme.typography.bodyLarge, color = VoiceColors.secondary)
            } else SelectionContainer { Text(turn.sourceText, style = MaterialTheme.typography.bodyLarge, color = VoiceColors.text) }
        }
    }
}

/** A quiet waveform at rest; recording state is expressed by the real microphone control. */
@Composable
private fun SenkoPresence(listening: Boolean) {
    Column(Modifier.fillMaxSize().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        Icon(Icons.Outlined.GraphicEq, null, Modifier.size(SenkoIconSize.hero), tint = VoiceColors.accent)
        Spacer(Modifier.height(20.dp))
        Text(stringResource(if (listening) R.string.voice_listening else R.string.voice_senko_empty), style = MaterialTheme.typography.titleMedium,
            color = VoiceColors.secondary, textAlign = TextAlign.Center)
    }
}

// -- Notes --

@Composable
internal fun VoiceNotesTab(
    model: VoiceWorkspaceModel, recognition: RecognitionState, showTranscript: Boolean, onShowTranscript: (Boolean) -> Unit,
    editing: Boolean, onDoneEditing: () -> Unit, onRename: () -> Unit,
) {
    val idle = !model.running && !model.busy && recognition == RecognitionState.IDLE
    BackHandler(enabled = editing, onBack = onDoneEditing)
    LaunchedEffect(model.running) { if (model.running) { onShowTranscript(true); onDoneEditing() } }
    Column(Modifier.fillMaxSize().padding(horizontal = 20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Row(
            Modifier.heightIn(min = 48.dp).clip(RoundedCornerShape(SenkoRadius.md)).clickable(role = Role.Button, onClick = onRename).padding(horizontal = 8.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text(model.title.ifBlank { stringResource(R.string.voice_untitled_meeting) }, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
            Icon(Icons.Outlined.Edit, stringResource(R.string.voice_rename_meeting), Modifier.size(SenkoIconSize.hero).border(SenkoBorder.regular, VoiceColors.line, CircleShape).padding(14.dp), tint = VoiceColors.secondary)
        }
        SenkoSegmented(
            listOf(true to stringResource(R.string.voice_transcript), false to stringResource(R.string.voice_notes_tab)),
            showTranscript, onShowTranscript, Modifier.padding(vertical = 8.dp),
        )
        Box(Modifier.weight(1f).fillMaxWidth()) {
            when {
                // style: exception (Chat content: the meeting's voice transcript, edited in place as a text body, with its earlier field and type)
                showTranscript && editing && idle -> OutlinedTextField(model.transcript, { model.transcript = it; model.persistMeeting() }, Modifier.fillMaxSize().padding(vertical = 8.dp), shape = RoundedCornerShape(18.dp), textStyle = MaterialTheme.typography.bodyLarge)
                showTranscript -> MeetingKaraokeTranscript(model.transcript, model.liveTranscript, model.running)
                model.notes.isNotBlank() -> Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(vertical = 12.dp)) {
                    SelectionContainer { com.usesenko.app.ui.markdown.MarkdownText(markdown = model.notes) }
                }
                else -> Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(stringResource(R.string.voice_notes_empty_title), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                    Spacer(Modifier.height(8.dp))
                    Text(stringResource(if (model.transcript.isBlank()) R.string.voice_notes_empty_body else R.string.voice_notes_ready_body),
                        style = MaterialTheme.typography.bodyMedium, color = VoiceColors.secondary, textAlign = TextAlign.Center)
                }
            }
        }
        if (model.transcript.isNotBlank() && !model.running) {
            SenkoActionButton(
                stringResource(if (model.busy) R.string.voice_creating_notes else if (model.notes.isBlank()) R.string.voice_create_notes else R.string.voice_update_notes),
                Icons.Outlined.Checklist, { onShowTranscript(false); model.createNotes() }, kind = SenkoActionKind.Secondary,
                enabled = idle, modifier = Modifier.padding(vertical = 6.dp),
            )
        }
        Text(stringResource(if (model.savedFile != null && !model.running) R.string.voice_saved else R.string.voice_meeting_notice),
            Modifier.padding(bottom = 4.dp), style = MaterialTheme.typography.bodySmall, color = VoiceColors.faint, textAlign = TextAlign.Center)
    }
}

/** The meeting transcript one sentence per line, newest in the accent colour. */
@Composable
private fun MeetingKaraokeTranscript(transcript: String, live: String, following: Boolean) {
    val lines = remember(transcript) { transcript.split(Regex("(?<=[.!?])\\s+|(?<=[。！？])\\s*|\\n+")).map(String::trim).filter(String::isNotEmpty) }
    val listState = rememberLazyListState()
    LaunchedEffect(transcript, live, following) {
        if (following) listState.animateScrollToItem(lines.size + if (live.isNotBlank()) 1 else 0)
    }
    LaunchedEffect(Unit) { listState.scrollToItem(lines.size + if (live.isNotBlank()) 1 else 0) }
    LazyColumn(Modifier.fillMaxSize(), state = listState, contentPadding = PaddingValues(vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
        if (lines.isEmpty() && live.isBlank()) item {
            Column(Modifier.fillParentMaxHeight().fillMaxWidth(), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
                Text(stringResource(if (following) R.string.voice_karaoke_listening else R.string.voice_karaoke_ready),
                    style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                if (!following) {
                    Spacer(Modifier.height(8.dp))
                    Text(stringResource(R.string.voice_karaoke_hint), style = MaterialTheme.typography.bodyMedium, color = VoiceColors.secondary, textAlign = TextAlign.Center)
                }
            }
        }
        itemsIndexed(lines) { index, line ->
            SelectionContainer {
                Text(line, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Medium,
                    color = if (live.isBlank() && index == lines.lastIndex) VoiceColors.accent else VoiceColors.secondary)
            }
        }
        if (live.isNotBlank()) item {
            Text(live, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.SemiBold, color = VoiceColors.accent)
        }
        item { Spacer(Modifier.height(1.dp)) }
    }
}
