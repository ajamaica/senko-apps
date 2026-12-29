package com.usesenko.app.ui.voice

import androidx.activity.compose.BackHandler
import androidx.compose.animation.Crossfade
import com.usesenko.app.ui.components.rememberSenkoConfirmation
import com.usesenko.app.ui.theme.senkoSpec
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
import com.usesenko.app.ui.components.SenkoIconButton
import androidx.compose.material.icons.automirrored.outlined.VolumeUp
import androidx.compose.material.icons.automirrored.outlined.VolumeOff
import androidx.compose.ui.text.style.TextOverflow
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.speech.RecognitionState
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.speech.SpeechRecognitionManager
import com.usesenko.app.speech.VoicePose
import com.usesenko.app.ui.chat.AudioWaveformView
import androidx.compose.foundation.Image
import androidx.compose.ui.res.painterResource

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
    val drafts = model.languageDrafts
    var picking by remember { mutableStateOf<Int?>(null) }
    val focus = remember { FocusRequester() }
    val focusManager = androidx.compose.ui.platform.LocalFocusManager.current
    val dismissTyping = { editingSide = null; focusManager.clearFocus() }
    BackHandler(enabled = editingSide != null) { dismissTyping() }
    val live = model.liveTranscript.takeIf { model.running && it.isNotBlank() }
    val active = model.running || model.busy || model.speaking
    val configuration = LocalConfiguration.current
    val listState = rememberFollowingList(model.turns, extra = if (live != null) 1 else 0)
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
    val speakerName = TranslateLanguageLabel.forTag(language(model.speaker)).title
    val choose = { side: Int -> picking = side }
    val type = {
        model.pause()
        editingSide = model.speaker
    }
    val controls: @Composable () -> Unit = {
        Column(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s8),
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
                val levels by SpeechRecognitionManager.audioLevels.collectAsState()
                if (model.running && !model.busy && !model.speaking) {
                    AudioWaveformView(levels, barColor = VoiceColors.accent)
                }
                HorizontalDivider(color = VoiceColors.line)
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    for (index in listOf(SIDE_A, SIDE_B)) {
                        if (index == SIDE_B) {
                            SenkoIconButton(Icons.Outlined.SwapHoriz, stringResource(R.string.voice_swap_languages),
                                model::swapLanguages, enabled = !active, modifier = Modifier.testTag("voice.swap"))
                        }
                        VoiceSpeaker(index, language(index), fullLabel(language(index)), model.speaker == index,
                            !active, { model.selectSpeaker(index) }, { choose(index) }, Modifier.weight(1f))
                    }
                }
                val status = when {
                    model.busy -> stringResource(R.string.voice_translating)
                    model.speaking -> stringResource(R.string.voice_translate_speaking)
                    model.running && recognition == RecognitionState.RECORDING -> stringResource(R.string.voice_listen_in, speakerName)
                    model.running -> stringResource(R.string.voice_translate_preparing)
                    else -> stringResource(if (model.turns.isEmpty()) R.string.voice_start_in else R.string.voice_next_up, speakerName)
                }
                Text(status, style = MaterialTheme.typography.bodyMedium, color = VoiceColors.secondary,
                    modifier = Modifier.testTag("voice.status"), textAlign = TextAlign.Center)
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    val typeLabel = stringResource(R.string.voice_type_in, fullLabel(language(model.speaker)))
                    VoiceSideAction(Icons.Outlined.Keyboard, stringResource(R.string.voice_type), type,
                        Modifier.weight(1f).testTag("voice.composer." + model.speaker)
                            .semantics { contentDescription = typeLabel })
                    VoiceMicButton(if (active) MicState.LISTENING else MicState.IDLE, levels, true, onMic,
                        identifier = "voice.auto", description = "$actionLabel. $listenHint")
                    VoiceSideAction(if (model.playTranslations) Icons.AutoMirrored.Outlined.VolumeUp else Icons.AutoMirrored.Outlined.VolumeOff,
                        stringResource(if (model.playTranslations) R.string.voice_sound_on else R.string.voice_sound_off),
                        { model.updatePlayTranslations(!model.playTranslations) }, Modifier.weight(1f).testTag("voice.sound"))
                }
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
                if (live != null) item(key = "live") {
                    Text(live, style = MaterialTheme.typography.bodyLarge, color = VoiceColors.text,
                        modifier = Modifier.padding(horizontal = SenkoSpace.s16))
                }
            }
            if (model.turns.isEmpty() && live == null && editingSide == null) {
                Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(SenkoSpace.s16),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                    for (index in listOf(model.speaker, VoiceConversation.other(model.speaker))) {
                        Text(voiceGreeting(language(index)), style = MaterialTheme.typography.displaySmall, fontWeight = FontWeight.Bold,
                            color = if (index == model.speaker) VoiceColors.text else VoiceColors.accent, textAlign = TextAlign.Center)
                    }
                    Text(stringResource(R.string.voice_translate_intro), Modifier.padding(top = SenkoSpace.s14),
                        style = MaterialTheme.typography.bodyLarge, color = VoiceColors.secondary, textAlign = TextAlign.Center)
                }
            }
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
            if (editingSide == null) {
                Column(Modifier.heightIn(max = configuration.screenHeightDp.dp * .55f)
                    .verticalScroll(rememberScrollState())) { controls() }
            } else controls()
        }
    }
    picking?.let { side ->
        VoiceLanguagePicker(language(side), languages, fullLabel,
            onPick = { model.setLanguage(side, it); picking = null }, onDismiss = { picking = null })
    }
}

private fun voiceGreeting(tag: String) = when (Locale.forLanguageTag(tag).language) {
    "en" -> "Hello."
    "es" -> "Hola."
    "fr" -> "Bonjour."
    "de" -> "Hallo."
    "it" -> "Ciao."
    "pt" -> "Olá."
    "ja" -> "こんにちは。"
    "zh" -> "你好。"
    "ko" -> "안녕하세요."
    "ru" -> "Привет."
    "ar" -> "مرحبًا"
    "hi" -> "नमस्ते।"
    else -> TranslateLanguageLabel.forTag(tag).title
}

@Composable
private fun VoiceSpeaker(side: Int, tag: String, label: String, selected: Boolean, enabled: Boolean,
    select: () -> Unit, choose: () -> Unit, modifier: Modifier) {
    val listenLabel = stringResource(R.string.voice_listen_in, label)
    val border = if (selected) VoiceColors.accent else VoiceColors.line
    Row(modifier.clip(CircleShape).background(VoiceColors.bubble).border(SenkoBorder.regular, border, CircleShape),
        verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f).heightIn(min = SenkoControl.hitArea).clickable(enabled = enabled, role = Role.RadioButton, onClick = select)
            .semantics { this.selected = selected; contentDescription = listenLabel }.testTag("voice.speaker.$side")
            .padding(start = SenkoSpace.s8), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4, Alignment.CenterHorizontally)) {
            if (selected) Icon(Icons.Outlined.Check, null, Modifier.size(SenkoIconSize.inline)
                .testTag("voice.speaker.selected.$side"), tint = VoiceColors.accent)
            Text(TranslateLanguageLabel.forTag(tag).title, style = MaterialTheme.typography.labelLarge,
                maxLines = 2, overflow = TextOverflow.Ellipsis, color = if (selected) VoiceColors.accent else VoiceColors.text)
        }
        VerticalDivider(Modifier.height(SenkoIconSize.large), color = VoiceColors.line)
        SenkoIconButton(Icons.Outlined.ExpandMore, stringResource(R.string.voice_choose_language) + " " + label,
            choose, enabled = enabled, modifier = Modifier.testTag("voice.language.$side"))
    }
}

@Composable
private fun VoiceSideAction(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String,
    action: () -> Unit, modifier: Modifier) {
    Column(modifier.clip(RoundedCornerShape(SenkoRadius.md)).clickable(role = Role.Button, onClick = action)
        .heightIn(min = SenkoControl.hitArea), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4, Alignment.CenterVertically)) {
        Icon(icon, null, Modifier.size(SenkoIconSize.large))
        Text(label, style = MaterialTheme.typography.labelMedium, textAlign = TextAlign.Center)
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun TranslationBubble(turn: VoiceTurn, label: (String) -> String, onReplay: () -> Unit, onCopied: (String) -> Unit) {
    val clipboard = LocalClipboardManager.current
    val copied = stringResource(R.string.voice_copied)
    Column(Modifier.fillMaxWidth().testTag("voice.turn." + turn.id), horizontalAlignment = if (turn.side == SIDE_A) AbsoluteAlignment.Right else AbsoluteAlignment.Left) {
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
            Spacer(Modifier.width(SenkoSpace.s8))
            if (turn.state == TurnState.DONE) {
                val confirmation = rememberSenkoConfirmation(copied)
                SenkoIconButton(Icons.Outlined.ContentCopy, stringResource(R.string.common_copy), {
                    clipboard.setText(AnnotatedString(turn.translatedText ?: turn.sourceText))
                    confirmation.confirm()
                }, confirmation = confirmation)
                SenkoIconButton(Icons.AutoMirrored.Outlined.VolumeUp, stringResource(R.string.voice_listen_again), onReplay)
            }
            if (turn.usedFallback) Icon(Icons.Outlined.Cloud, stringResource(R.string.voice_translated_online), Modifier.size(SenkoIconSize.inline), tint = VoiceColors.faint)
        }
    }
}

// -- Senko --

@Composable
internal fun VoiceSenkoTab(model: VoiceWorkspaceModel) {
    val live = model.liveTranscript.takeIf { model.running && it.isNotBlank() }
    val listening = model.running && !model.busy && !model.speaking
    val listState = rememberFollowingList(model.turns, extra = if (listening) 1 else 0)
    if (model.turns.isEmpty()) {
        SenkoPresence(listening, model.pose, live)
        return
    }
    LazyColumn(Modifier.fillMaxSize(), state = listState, contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        items(model.turns, key = { it.id }) { turn -> ChatBubble(turn) }
        if (listening) item(key = "live") {
            Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
                    VoiceCat(true, model.pose, Modifier.size(SenkoIconSize.hero))
                    val levels by SpeechRecognitionManager.audioLevels.collectAsState()
                    AudioWaveformView(levels, Modifier.weight(1f), VoiceColors.accent)
                }
                if (live != null) ChatBubble(VoiceTurn(-1, SIDE_A, model.firstLanguage, null, live), Modifier.alpha(0.6f))
            }
        }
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

@Composable
private fun VoiceCat(listening: Boolean, pose: VoicePose, modifier: Modifier) {
    val image = if (!listening) R.drawable.voice_welcome else when (pose) {
        VoicePose.SOFT -> R.drawable.voice_soft
        VoicePose.STEADY -> R.drawable.voice_listening
        VoicePose.LIVELY -> R.drawable.voice_lively
    }
    Crossfade(image, modifier, animationSpec = senkoSpec(SenkoMotion.QUICK), label = "voicePose") { resource ->
        Image(painterResource(resource), null, Modifier.fillMaxSize())
    }
}

@Composable
private fun SenkoPresence(listening: Boolean, pose: VoicePose, live: String?) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(SenkoSpace.s24),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(SenkoSpace.s14, Alignment.CenterVertically)) {
        VoiceCat(listening, pose, Modifier.size(SenkoIconSize.hero * 3))
        if (listening) {
            val levels by SpeechRecognitionManager.audioLevels.collectAsState()
            AudioWaveformView(levels, Modifier.widthIn(max = SenkoIconSize.hero * 5), VoiceColors.accent)
        }
        Text(stringResource(if (listening) R.string.voice_listening_now else R.string.voice_talk),
            style = if (listening) MaterialTheme.typography.headlineSmall else MaterialTheme.typography.headlineMedium,
            fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        val description = if (listening) live else stringResource(R.string.voice_example)
        if (!description.isNullOrBlank()) Text(description, style = MaterialTheme.typography.bodyLarge,
            color = VoiceColors.secondary, textAlign = TextAlign.Center)
    }
}

/** The meeting transcript one sentence per line, newest in the accent colour. */
@Composable
internal fun MeetingKaraokeTranscript(transcript: String, live: String, following: Boolean) {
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
