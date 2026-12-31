package com.usesenko.app.ui.chat.voice

import com.usesenko.app.ui.direction.startAlignedLeft
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.AnimationSpec
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Hub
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
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.coerceIn
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.speech.RecognitionState
import com.usesenko.app.speech.SpeechRecognitionManager
import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.senkoSpec
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import com.usesenko.app.ui.theme.rememberSenkoHaptics

private const val LOG_CATEGORY = "VoicePanel"

/**
 * The panel's process state. Only [expanded] survives a restart.
 *
 * Distinct from [com.usesenko.app.ui.chat.ComposerInputModePrefs], which is a
 * per-launch choice of composer mode rather than the panel's own layout.
 */
object VoiceModePrefs {
    private const val STORE = "voice_prefs"
    private const val KEY_EXPANDED = "voice.panel.expanded"

    private var store: SharedPreferences? = null
    private var expandedState by mutableStateOf(true)

    /** The composer always opens in text mode, so this starts false in every process. */
    var isVoiceActive by mutableStateOf(false)

    /** Consumed once by the next panel to mount. */
    var enteredFromText = false

    /** In memory only: persisted, a reply after a restart could match it and never be read. */
    var lastSpokenAssistantKey = 0

    var expanded: Boolean
        get() = expandedState
        set(value) {
            expandedState = value
            store?.edit()?.putBoolean(KEY_EXPANDED, value)?.apply()
        }

    fun init(context: Context) {
        if (store != null) return
        val prefs = context.applicationContext.getSharedPreferences(STORE, Context.MODE_PRIVATE)
        store = prefs
        expandedState = prefs.getBoolean(KEY_EXPANDED, true)
    }
}

private val CompactBase = 92.dp
private val ExpandedBase = 228.dp

/** Replaces the composer's field while voice mode is on: dictation, review and conversation. */
@Composable
fun InlineVoiceInputPanel(
    providerRepository: ProviderRepository,
    inputText: String,
    onInputTextChange: (String) -> Unit,
    /** Asked on every tap, because a grant can race an earlier denial. */
    ensureMicPermission: suspend () -> Boolean,
    modifier: Modifier = Modifier,
    assistantBusy: Boolean = false,
    assistantError: String? = null,
    /** The chat's browser is over this panel: the conversation pauses and the microphone stays off. */
    covered: Boolean = false,
    /** [covered] at this moment: a result can come before the panel hears that the browser opened. */
    isCovered: () -> Boolean = { covered },
    onConversationSend: (String) -> Unit = {},
    conversationContextProvider: () -> com.usesenko.app.speech.correction.ConversationContext = {
        com.usesenko.app.speech.correction.ConversationContext.EMPTY
    },
) {
    val scope = rememberCoroutineScope()
    val sttState by SpeechRecognitionManager.state.collectAsState()
    val levels by SpeechRecognitionManager.audioLevels.collectAsState()
    val panelContext = LocalContext.current
    VoiceModePrefs.init(panelContext)
    val conversationPrefs = remember { panelContext.getSharedPreferences("voice_prefs", 0) }
    var conversational by remember { mutableStateOf(conversationPrefs.getBoolean("conversational", true)) }
    var conversationRunning by remember { mutableStateOf(false) }
    var waitingForReply by remember { mutableStateOf(false) }
    var replyStarted by remember { mutableStateOf(false) }
    val turnGate = remember { com.usesenko.app.speech.VoiceTurnGate() }
    val latestSend by rememberUpdatedState(onConversationSend)
    val latestBusy by rememberUpdatedState(assistantBusy)
    val latestCovered by rememberUpdatedState(isCovered)
    val speaking by com.usesenko.app.speech.VoiceOutputState.isSpeaking.collectAsState()
    val synthesizing by com.usesenko.app.speech.VoiceOutputState.isSynthesizing.collectAsState()
    var liveHypothesis by remember { mutableStateOf("") }
    fun pauseConversation() {
        liveHypothesis = ""
        conversationRunning = false
        waitingForReply = false
        turnGate.cancel()
        SpeechRecognitionManager.conversationalCapture = false
        SpeechRecognitionManager.cancelRecording()
    }
    val enteredVoiceExplicitly = remember { VoiceModePrefs.enteredFromText }
    var expanded by remember { mutableStateOf(VoiceModePrefs.expanded) }
    var transcript by remember { mutableStateOf(inputText) }
    var isEditing by remember { mutableStateOf(false) }
    var editSnapshot by remember { mutableStateOf<String?>(null) }

    fun leaveEditMode() {
        val before = editSnapshot
        isEditing = false
        editSnapshot = null
        // What the user changed by hand teaches the corrector; nothing to teach without a snapshot.
        if (before != null) {
            com.usesenko.app.speech.correction.VoiceCorrection.captureTranscriptEdit(panelContext, before = before, after = transcript)
        }
    }

    var isCorrecting by remember { mutableStateOf(false) }
    var showCorrectionConsent by remember { mutableStateOf(false) }
    var permissionDenied by remember { mutableStateOf(false) }
    var transcribeError by remember { mutableStateOf<String?>(null) }
    var showModelSelector by remember { mutableStateOf(false) }
    val config by providerRepository.config.collectAsState()
    val choice = remember(config) { providerRepository.resolveVoiceInputChoice() }
    val isTranscribing = sttState == RecognitionState.FINISHING
    val isRecording = sttState == RecognitionState.STARTING || sttState == RecognitionState.RECORDING
    /** The text a capture appends its finals to. */
    var captureBase by remember { mutableStateOf("") }
    // Capture starts from effects that outlive the composition that launched them.
    val latestChoice by rememberUpdatedState(choice)
    val latestInput by rememberUpdatedState(inputText)
    val micGate = remember { MicRequestGate() }

    fun persistExpanded(value: Boolean) {
        expanded = value
        VoiceModePrefs.expanded = value
    }

    fun setTranscript(text: String) {
        transcript = text
        if (latestInput != text) onInputTextChange(text)
    }

    // Chat and the editors' Ask Senko panel, the hosts of this panel, provide the note host.
    val notes = LocalSenkoPassingNotes.current
    fun toast(message: Int) = notes.show(panelContext.getString(message),
        if (message == R.string.voice_correction_none_needed) Icons.Outlined.Check else Icons.Outlined.ErrorOutline)

    fun runCorrection() {
        val sent = transcript.trim()
        if (sent.isEmpty() || isCorrecting) return
        val engine = com.usesenko.app.speech.correction.VoiceCorrection.engine(panelContext)
        if (engine == null) {
            toast(R.string.voice_correction_failed)
            return
        }
        isCorrecting = true
        scope.launch {
            try {
                val conversation = withContext(Dispatchers.Default) {
                    runCatching { conversationContextProvider() }
                        .onFailure { AppLogger.warning(LOG_CATEGORY, "correction context failed: ${it.javaClass.simpleName}") }
                        .getOrDefault(com.usesenko.app.speech.correction.ConversationContext.EMPTY)
                }
                val suggestion = engine.correct(sent, context = conversation)
                if (!correctionStillCurrent(sent, transcript, isEditing)) return@launch
                when (correctionResult(suggestion)) {
                    CorrectionResult.APPLY -> {
                        setTranscript(suggestion.corrected)
                        // A capture in progress must append to the corrected text.
                        captureBase = suggestion.corrected
                        com.usesenko.app.speech.correction.VoiceCorrection
                            .captureSuggestionAccepted(panelContext, suggestion.original, suggestion.corrected, suggestion.diffSummary)
                    }
                    CorrectionResult.NONE_NEEDED -> toast(R.string.voice_correction_none_needed)
                    CorrectionResult.FAILED -> toast(R.string.voice_correction_failed)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                AppLogger.warning(LOG_CATEGORY, "correction failed: ${e.javaClass.simpleName}")
                if (correctionStillCurrent(sent, transcript, isEditing)) toast(R.string.voice_correction_failed)
            } finally {
                isCorrecting = false
            }
        }
    }

    fun startCapture() {
        if (latestCovered()) return
        // A session someone else owns must keep its turn, and startRecording would ignore this one.
        if (SpeechRecognitionManager.state.value != RecognitionState.IDLE) return
        SpeechRecognitionManager.conversationalCapture = conversational
        if (latestBusy || speaking || synthesizing) return
        val captureToken = turnGate.begin()
        if (conversational) {
            conversationRunning = true
            com.usesenko.app.speech.VoiceOutputState.init(panelContext)
            com.usesenko.app.speech.VoiceOutputState.setMuted(false)
            com.usesenko.app.speech.VoiceOutputState.setEnabled(true)
        }
        val selected = latestChoice
        SpeechRecognitionManager.selectEngine(if (selected.isSystem) "system" else "provider")
        (SpeechRecognitionManager.availableEngines()
            .firstOrNull { it.id == "system" } as? com.usesenko.app.speech.SystemSpeechRecognitionEngine)
            ?.preferOffline = selected.systemPreferOffline == true
        captureBase = transcript
        liveHypothesis = ""
        transcribeError = null
        SpeechRecognitionManager.startRecording(
            // Show hypotheses without writing them into the draft or sending.
            onPartialOrFinal = { text, isFinal ->
                if (isEditing) return@startRecording
                if (!isFinal) {
                    if (turnGate.isCurrent(captureToken)) liveHypothesis = text
                    return@startRecording
                }
                liveHypothesis = ""
                if (!turnGate.acceptFinal(captureToken, text, covered = latestCovered())) return@startRecording
                val joined = joinCapturedText(captureBase, text)
                captureBase = joined
                setTranscript(joined)
                // Only recognition finals can send; existing drafts and edits never do.
                if (conversational && conversationRunning && !latestBusy) {
                    turnGate.cancel()
                    waitingForReply = true
                    replyStarted = false
                    SpeechRecognitionManager.cancelRecording()
                    latestSend(joined)
                    // A send can clear the external draft within the same frame;
                    // do not depend on an inputText change being observed.
                    transcript = ""
                    captureBase = ""
                }
            },
            onError = { error, message ->
                if (!turnGate.isCurrent(captureToken)) return@startRecording
                conversationRunning = false
                liveHypothesis = ""
                turnGate.cancel()
                when (error) {
                    // Silence is not a failure worth a line.
                    com.usesenko.app.speech.RecognitionError.NO_MATCH -> Unit
                    com.usesenko.app.speech.RecognitionError.PERMISSION_DENIED -> permissionDenied = true
                    else -> transcribeError =
                        recognitionFailureText(message, panelContext.getString(R.string.voice_recognition_failed))
                }
            },
        )
    }

    /** One permission wait at a time, and a send during that wait calls the capture off. */
    suspend fun startCaptureWithPermission() {
        val request = micGate.begin() ?: return
        try {
            val granted = ensureMicPermission()
            if (!micGate.isWanted(request)) return
            permissionDenied = !granted
            if (!granted) {
                pauseConversation()
                return
            }
            if (isEditing) leaveEditMode()
            startCapture()
        } finally {
            micGate.finish()
        }
    }

    fun handleMicTap() {
        if (isTranscribing) {
            pauseConversation()
            return
        }
        if (isRecording) {
            SpeechRecognitionManager.stopRecording()
            return
        }
        scope.launch { startCaptureWithPermission() }
    }

    LaunchedEffect(Unit) {
        // Arriving from the text composer opens the panel full size, once.
        val fromText = VoiceModePrefs.enteredFromText
        VoiceModePrefs.enteredFromText = false
        if (fromText) persistExpanded(true)
        // Dictionaries load before the mic is first used.
        com.usesenko.app.speech.correction.VoiceCorrection.warmUp(panelContext)
        // Each creation appends to the group list: Voice Input first, so it lists above Voice Output.
        providerRepository.ensureDefaultVoiceInputGroup()
        providerRepository.ensureDefaultVoiceOutputGroup()
        SpeechRecognitionManager.refreshSupportedLocales()
        // The draft as it is now is what a capture appends to.
        transcript = inputText
        val autoStart = conversational && enteredVoiceExplicitly && inputText.isBlank() && !latestBusy
        if (autoStart) startCaptureWithPermission()
    }
    LaunchedEffect(covered) { if (covered) pauseConversation() }
    LaunchedEffect(assistantBusy) {
        if (waitingForReply && assistantBusy) replyStarted = true
    }
    LaunchedEffect(conversationRunning, waitingForReply, replyStarted, assistantBusy, speaking, synthesizing, assistantError, inputText) {
        if (waitingForReply && replyStarted && !assistantBusy && assistantError != null) { pauseConversation(); return@LaunchedEffect }
        if (conversationRunning && waitingForReply && replyStarted && !assistantBusy && !speaking && !synthesizing && inputText.isBlank()) {
            delay(900) // Let final TTS enqueue and the speaker settle before opening the mic.
            waitingForReply = false
            replyStarted = false
            // The flags above restart this effect, which must not take the permission wait with it.
            scope.launch { startCaptureWithPermission() }
        }
    }
    val lifecycleOwner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    androidx.compose.runtime.DisposableEffect(lifecycleOwner) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            if (event == androidx.lifecycle.Lifecycle.Event.ON_PAUSE) pauseConversation()
            // The notice below sends people to settings; pick up what they changed there.
            if (event == androidx.lifecycle.Lifecycle.Event.ON_RESUME) SpeechRecognitionManager.refreshAvailability()
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer); pauseConversation() }
    }
    // Keyed on inputText alone: a conversation send clears transcript first, and adding it here
    // would treat that clear as an external change.
    LaunchedEffect(inputText) {
        val change = externalInputChange(inputText, transcript)
        if (change == ExternalInputChange.NONE) return@LaunchedEffect
        transcript = inputText
        captureBase = inputText
        if (change == ExternalInputChange.SENT) {
            micGate.abandon()
            if (SpeechRecognitionManager.state.value != RecognitionState.IDLE) {
                liveHypothesis = ""
                turnGate.cancel()
                SpeechRecognitionManager.cancelRecording()
            }
            leaveEditMode()
            if (!conversationRunning) persistExpanded(false)
        }
    }
    LaunchedEffect(transcript) {
        if (transcript.isNotEmpty() && !expanded) persistExpanded(true)
    }

    // No engine covers both a device without a speech service and no transcription provider
    // configured in Senko. The composer's toggle stays, so the user can always leave.
    val engineAvailable by SpeechRecognitionManager.isAvailable.collectAsState()
    if (!engineAvailable) {
        VoiceEngineUnavailableNotice(expanded, modifier)
        return
    }

    val visibleTranscript = listOf(transcript, liveHypothesis).filter { it.isNotBlank() }.joinToString(" ")
    Column(
        modifier = modifier.fillMaxWidth().animateContentSize(animationSpec = senkoSpec(SenkoMotion.STANDARD))
            .padding(vertical = 4.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            val talking = isRecording || conversationRunning
            SenkoIconButton(
                if (talking) Icons.Default.Pause else Icons.Default.Mic,
                stringResource(if (talking) R.string.voice_panel_pause_conversation else R.string.voice_panel_start_dictation),
                onClick = { if (conversational && conversationRunning) pauseConversation() else handleMicTap() },
                selected = null, tone = SenkoIconTone.Ember,
            )
            Box(Modifier.weight(1f).heightIn(min = 32.dp), contentAlignment = Alignment.Center) {
                if (isRecording) InlineMiniWaveform(levels)
                else Text(
                    when {
                        permissionDenied -> stringResource(R.string.voice_panel_mic_needed)
                        waitingForReply -> stringResource(
                            if (speaking) R.string.voice_panel_senko_speaking
                            else if (synthesizing) R.string.voice_panel_preparing_voice
                            else R.string.voice_panel_senko_thinking,
                        )
                        isTranscribing -> stringResource(R.string.voice_panel_recognizing)
                        transcript.isNotEmpty() -> stringResource(R.string.voice_panel_ready)
                        else -> stringResource(R.string.voice_panel_idle_ready)
                    }, style = MaterialTheme.typography.bodyMedium, color = ChatColors.secondaryText,
                    textAlign = TextAlign.Center,
                )
            }
            if (transcript.isNotEmpty()) {
                SenkoIconButton(
                    if (isEditing) Icons.Default.Close else Icons.Default.Edit,
                    stringResource(if (isEditing) R.string.voice_done_editing else R.string.voice_panel_edit_text),
                    onClick = {
                        if (isEditing) leaveEditMode() else {
                            pauseConversation()
                            editSnapshot = transcript
                            isEditing = true
                        }
                    },
                    selected = null, tone = SenkoIconTone.Muted,
                )
            }
            SenkoIconButton(Icons.Default.Settings, stringResource(R.string.voice_panel_settings), onClick = {
                pauseConversation()
                showModelSelector = true
            }, selected = null, tone = SenkoIconTone.Muted)
        }
        if (visibleTranscript.isNotEmpty() || isEditing) {
            TranscriptArea(
                transcript = if (isEditing) transcript else visibleTranscript,
                isEditing = isEditing,
                onTranscriptChange = { setTranscript(it) },
                onBeginEdit = { pauseConversation(); editSnapshot = transcript; isEditing = true },
                onClearAll = { pauseConversation(); setTranscript("") },
            )
        }
        transcribeError?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = ChatColors.secondaryText) }
    }

    if (showCorrectionConsent) {
        // Consent covers storing learning data, not correction, so "not now" still corrects.
        // Dismissing is not an answer: the question comes back next time.
        val consent = com.usesenko.app.speech.correction.VoiceCorrectionConsent
        SenkoDialog(
            title = stringResource(R.string.voice_correction_consent_title),
            text = stringResource(R.string.voice_correction_consent_body),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.voice_correction_consent_not_now), Icons.Outlined.Close) {
                    consent.setPrompted(panelContext, true)
                    showCorrectionConsent = false
                    runCorrection()
                },
                SenkoDialogAction(stringResource(R.string.voice_correction_consent_enable), Icons.Outlined.Check, SenkoActionKind.Primary) {
                    consent.setEnabled(panelContext, true)
                    consent.setPrompted(panelContext, true)
                    showCorrectionConsent = false
                    runCorrection()
                },
            ),
            onDismiss = { showCorrectionConsent = false },
        )
    }

    if (showModelSelector) {
        val correctionOffered = transcript.isNotBlank() && !isEditing && !isCorrecting
        VoiceInputPickerSheet(
            providerRepository = providerRepository,
            conversational = conversational,
            onConversationChange = { value ->
                pauseConversation()
                conversational = value
                conversationPrefs.edit().putBoolean("conversational", value).apply()
            },
            onCorrectTranscript = if (!correctionOffered) null else {
                {
                    if (com.usesenko.app.speech.correction.VoiceCorrectionConsent.hasPrompted(panelContext)) {
                        runCorrection()
                    } else {
                        // Ask first; the sheet makes way for the question.
                        showModelSelector = false
                        showCorrectionConsent = true
                    }
                }
            },
            onDismiss = { showModelSelector = false },
        )
    }
}

@Composable
private fun TranscriptArea(
    transcript: String,
    isEditing: Boolean,
    onTranscriptChange: (String) -> Unit,
    onBeginEdit: () -> Unit,
    onClearAll: () -> Unit,
) {
    val bandMax = 110.dp
    if (isEditing) TranscriptEditor(transcript, bandMax, onTranscriptChange)
    else TranscriptReader(transcript, bandMax, onBeginEdit, onClearAll)
}

@Composable
private fun TranscriptEditor(transcript: String, bandMax: Dp, onTranscriptChange: (String) -> Unit) {
    val focus = remember { FocusRequester() }
    var field by remember { mutableStateOf(TextFieldValue(transcript, TextRange(transcript.length))) }
    LaunchedEffect(Unit) { focus.requestFocus() }
    BasicTextField(
        value = if (field.text == transcript) field else TextFieldValue(transcript, TextRange(transcript.length)),
        onValueChange = {
            field = it
            if (it.text != transcript) onTranscriptChange(it.text)
        },
        // style: exception (Chat content: the voice transcript in the chat composer's voice panel keeps the composer's type)
        textStyle = MaterialTheme.typography.bodyLarge.copy(fontSize = 16.sp,
            textAlign = TextAlign.Center,
            color = MaterialTheme.colorScheme.onSurface,
        ),
        cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
        modifier = Modifier
            .fillMaxWidth()
            .focusRequester(focus)
            .heightIn(min = 28.dp, max = bandMax)
            .padding(horizontal = 8.dp)
            .verticalScroll(rememberScrollState()),
    )
}

@Composable
private fun TranscriptReader(transcript: String, bandMax: Dp, onBeginEdit: () -> Unit, onClearAll: () -> Unit) {
    val scroll = rememberScrollState()
    LaunchedEffect(transcript, scroll.maxValue) { scroll.scrollTo(scroll.maxValue) }
    val latestBeginEdit by rememberUpdatedState(onBeginEdit)
    val latestClearAll by rememberUpdatedState(onClearAll)
    val editLabel = stringResource(R.string.voice_panel_edit_text)
    val clearLabel = stringResource(R.string.voice_panel_delete)
    val haptics = rememberSenkoHaptics()
    Text(
        text = transcript,
        style = MaterialTheme.typography.bodyLarge,
        color = MaterialTheme.colorScheme.onSurface,
        textAlign = TextAlign.Center,
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(max = bandMax)
            .padding(horizontal = 8.dp)
            .verticalScroll(scroll)
            .pointerInput(Unit) {
                detectTapGestures(onDoubleTap = { latestBeginEdit() }, onLongPress = { haptics.longPress(); latestClearAll() })
            }
            .semantics {
                // The gestures above cannot be found with a screen reader.
                customActions = listOf(
                    CustomAccessibilityAction(editLabel) { latestBeginEdit(); true },
                    CustomAccessibilityAction(clearLabel) { latestClearAll(); true },
                )
            },
    )
}

@Composable
private fun InlineMiniWaveform(levels: List<Float>) {
    val listening = stringResource(R.string.voice_panel_tip_listening)
    val color = MaterialTheme.colorScheme.primary
    // Eased, no bounce (SenkoMotion); reduced motion still shows the level, at once.
    val spec: AnimationSpec<Float> = senkoSpec(SenkoMotion.QUICK)
    val heights = levels.takeLast(WAVEFORM_BARS).mapIndexed { slot, level ->
        key(slot) { animateFloatAsState(waveformBarHeightDp(level), spec, label = "voiceBar") }
    }
    val bars = heights.size
    // A fixed box as tall as the tallest bar: the heights are read while drawing, so a new level
    // redraws the bars without recomposing or measuring anything.
    Canvas(
        Modifier
            .size(width = (WAVEFORM_BAR_WIDTH_DP * bars + WAVEFORM_BAR_GAP_DP * (bars - 1).coerceAtLeast(0)).dp, height = WAVEFORM_BAR_MAX_DP.dp)
            .semantics { contentDescription = listening },
    ) {
        val width = WAVEFORM_BAR_WIDTH_DP.dp.toPx()
        val pitch = width + WAVEFORM_BAR_GAP_DP.dp.toPx()
        val radius = CornerRadius(width / 2, width / 2)
        heights.forEachIndexed { slot, state ->
            val height = state.value.coerceIn(WAVEFORM_BAR_MIN_DP, WAVEFORM_BAR_MAX_DP).dp.toPx()
            // The Row this replaces laid the bars out from the reading start.
            val left = startAlignedLeft(slot * pitch, width, size.width, layoutDirection)
            drawRoundRect(color, Offset(left, (size.height - height) / 2), Size(width, height), radius)
        }
    }
}

private const val WAVEFORM_BAR_WIDTH_DP = 3f
private const val WAVEFORM_BAR_GAP_DP = 3f

/**
 * Nothing can transcribe. Two ways out, because the cause can be either side:
 *  - the device's speech service is off or missing → open its voice settings.
 *  - no ASR provider is configured in Senko → open Provider settings.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun VoiceEngineUnavailableNotice(expanded: Boolean, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    Column(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = if (expanded) ExpandedBase else CompactBase)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            stringResource(R.string.voice_panel_no_engine_title),
            style = MaterialTheme.typography.titleSmall,
            color = MaterialTheme.colorScheme.onSurface,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(4.dp))
        Text(
            stringResource(R.string.voice_panel_no_engine_body),
            style = MaterialTheme.typography.bodySmall,
            color = ChatColors.secondaryText,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(12.dp))
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            SenkoActionButton(stringResource(R.string.voice_panel_no_engine_open_system), Icons.Default.Settings, onClick = {
                context.openFirst(
                    Intent("android.settings.VOICE_INPUT_SETTINGS"),
                    Intent(android.provider.Settings.ACTION_SETTINGS),
                )
            }, kind = SenkoActionKind.Secondary)
            SenkoActionButton(stringResource(R.string.voice_panel_no_engine_open_providers), Icons.Outlined.Hub, onClick = {
                context.openFirst(Intent(Intent.ACTION_VIEW, Uri.parse("senko://settings/providers")))
            }, kind = SenkoActionKind.Secondary)
        }
    }
}

/** OEMs differ in which settings screens exist, so each target may be missing. */
private fun Context.openFirst(vararg intents: Intent) {
    for (intent in intents) {
        try {
            startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            return
        } catch (e: RuntimeException) {
            AppLogger.warning(LOG_CATEGORY, "could not open ${intent.action}: ${e.javaClass.simpleName}")
        }
    }
}
