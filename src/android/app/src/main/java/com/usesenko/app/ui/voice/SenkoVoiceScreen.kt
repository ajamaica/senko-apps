package com.usesenko.app.ui.voice

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.NoteAdd
import androidx.compose.material.icons.automirrored.outlined.VolumeUp
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.usesenko.app.R
import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoBanner
import com.usesenko.app.ui.components.SenkoBannerAction
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.SenkoApp
import com.usesenko.app.speech.RecognitionState
import com.usesenko.app.speech.SpeechRecognitionManager
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTone
import com.usesenko.app.ui.components.SenkoMenuTrailing

/** Locales offered even when the recognizer doesn't list them, so common pairs are always there. */
private val COMMON_LANGUAGES = listOf("en-US", "en-GB", "es-ES", "es-MX", "fr-FR", "de-DE", "it-IT", "pt-BR", "pt-PT", "ja-JP",
    "ko-KR", "zh-CN", "zh-TW", "ru-RU", "ar-SA", "hi-IN", "id-ID", "th-TH", "tr-TR", "pl-PL", "ro-RO", "nl-NL", "ms-MY", "fil-PH", "vi-VN")

/**
 * Whether Voice is open, and its tabs' workspaces. Kept at process level so a layout change
 * (rotation moves Home between its phone and sidebar layouts) reopens the same conversation.
 */
internal object VoiceSession {
    var open by mutableStateOf(false)
    val models = mutableMapOf<VoiceMode, VoiceWorkspaceModel>()

    /** Closing Voice ends every tab's microphone, playback and chat. */
    fun close() {
        open = false
        models.values.forEach { it.close() }
        models.clear()
    }
}

/** Voice: Notes, Translate and Senko as tabs in one full-screen window. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun SenkoVoiceScreen(onClose: () -> Unit) {
    val context = LocalContext.current
    val app = context.applicationContext as SenkoApp
    val prefs = remember { VoicePrefs(app) }
    var tab by rememberSaveable { mutableStateOf(prefs.tab) }
    val models = VoiceSession.models
    val model = remember(tab) { models.getOrPut(tab) { VoiceWorkspaceModel(app, tab) } }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event -> if (event == Lifecycle.Event.ON_PAUSE) models.values.forEach { it.pause() } }
        lifecycle.addObserver(observer)
        onDispose {
            lifecycle.removeObserver(observer)
            // Still open means Home only moved; keep the conversation and just stop listening.
            if (VoiceSession.open) models.values.forEach { it.pause() } else VoiceSession.close()
        }
    }

    val recognition by SpeechRecognitionManager.state.collectAsState()
    val levels by SpeechRecognitionManager.audioLevels.collectAsState()
    var permissionDenied by remember { mutableStateOf(false) }
    var pendingStart by remember { mutableStateOf<(() -> Unit)?>(null) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        permissionDenied = !allowed
        if (allowed && lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) pendingStart?.invoke()
        pendingStart = null
    }
    val start: () -> Unit = {
        if (tab == VoiceMode.MEETING && model.notePage == NotePage.LIBRARY && model.savedFile != null) model.newMeeting()
        if (tab != VoiceMode.MEETING || model.notePage != NotePage.LIBRARY || model.savedFile == null) model.start()
    }
    val onMic: () -> Unit = {
        when {
            tab == VoiceMode.ASSISTANT && (model.busy || model.speaking) -> model.stop()
            model.running -> model.pause()
            model.busy || model.speaking -> model.stop()
            ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED -> start()
            else -> { pendingStart = start; permission.launch(Manifest.permission.RECORD_AUDIO) }
        }
    }
    val micState = when {
        model.busy || model.speaking -> MicState.STOP
        model.running -> MicState.LISTENING
        recognition == RecognitionState.FINISHING -> MicState.BUSY
        else -> MicState.IDLE
    }

    val supported by SpeechRecognitionManager.supportedLocales.collectAsState()
    val speechTags = remember(supported) { supported.map(Locale::toLanguageTag) }
    val translateLanguages = remember(speechTags, model.firstLanguage, model.secondLanguage) {
        val list = VoiceLanguageCatalog.build(speechTags, VoiceTranslator.translateCodes(), COMMON_LANGUAGES + model.firstLanguage + model.secondLanguage)
        list.sortedBy { VoiceLanguageCatalog.label(it, list).lowercase() }
    }
    val spokenLanguages = remember(speechTags, model.firstLanguage) {
        val list = (speechTags + COMMON_LANGUAGES + model.firstLanguage).distinct()
        list.sortedBy { VoiceLanguageCatalog.label(it, list).lowercase() }
    }
    val languages = if (tab == VoiceMode.TRANSLATE) translateLanguages else spokenLanguages
    val label: (String) -> String = { VoiceLanguageCatalog.label(it, languages) }

    val clipboard = LocalClipboardManager.current
    val copiedText = stringResource(R.string.voice_copied)
    var confirmClear by remember { mutableStateOf(false) }
    var confirmNew by remember { mutableStateOf(false) }
    var notesEditing by remember { mutableStateOf(false) }
    var translateTyping by remember { mutableStateOf(false) }
    var renaming by remember { mutableStateOf(false) }
    val tabs = listOf(
        VoiceTab(VoiceMode.MEETING, stringResource(R.string.voice_notes_tab), Icons.Outlined.Description, "voice.tab.notes"),
        VoiceTab(VoiceMode.TRANSLATE, stringResource(R.string.voice_translate), Icons.Outlined.Translate, "voice.tab.translate"),
        VoiceTab(VoiceMode.ASSISTANT, "Senko", Icons.Outlined.GraphicEq, "voice.tab.senko"),
    )

    // Voice is its own window, above any host of the screen behind it, so it shows its own notes ("Copied").
    val notes = rememberSenkoPassingNoteState()
    VoiceWindow(onDismiss = onClose) {
      CompositionLocalProvider(LocalSenkoPassingNotes provides notes) {
        val backToNotes = tab == VoiceMode.MEETING && model.notePage != NotePage.LIBRARY
        val back = if (backToNotes) model::showLibrary else onClose
        val shareScope = rememberCoroutineScope()
        val shareText: (String) -> Unit = { text ->
            context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, text)
            }, null))
        }
        val share = { shareText(model.meetingShareText()) }
        val shareEntry: (VoiceArchiveEntry) -> Unit = { entry ->
            shareScope.launch {
                val text = withContext(Dispatchers.IO) { runCatching { entry.file.readText() }.getOrNull() }
                if (text != null) shareText(text)
            }
        }
        BackHandler(onBack = back)
        if (confirmClear) {
            SenkoDialog(stringResource(R.string.voice_clear_title), stringResource(R.string.voice_clear_detail),
                actions = listOf(
                    SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close) { confirmClear = false },
                    SenkoDialogAction(stringResource(R.string.voice_clear_conversation), Icons.Outlined.DeleteOutline,
                        SenkoActionKind.Destructive) {
                        confirmClear = false
                        model.clearConversation()
                    },
                ), onDismiss = { confirmClear = false })
        }
        if (confirmNew) {
            SenkoDialog(stringResource(R.string.voice_note_confirmation), stringResource(R.string.voice_keep_note),
                actions = listOf(
                    SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close) { confirmNew = false },
                    SenkoDialogAction(stringResource(R.string.voice_new_note), Icons.Outlined.Add, SenkoActionKind.Primary) {
                        confirmNew = false
                        model.newMeeting()
                    },
                ), onDismiss = { confirmNew = false })
        }
        val pendingDelete = model.pendingDeleteNote
        if (pendingDelete != null) {
            val targetName = when (pendingDelete) {
                is VoiceWorkspaceModel.PendingNoteDelete.Archived -> pendingDelete.entry.title
                VoiceWorkspaceModel.PendingNoteDelete.CurrentDraft -> stringResource(R.string.voice_current_draft)
            }
            val message = stringResource(
                if (pendingDelete is VoiceWorkspaceModel.PendingNoteDelete.Archived) R.string.voice_delete_note_saved_detail
                else R.string.voice_delete_note_draft_detail,
            )
            SenkoDialog(
                title = stringResource(R.string.voice_delete_note_confirm_title, targetName),
                text = message,
                actions = listOf(
                    SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close) { model.pendingDeleteNote = null },
                    SenkoDialogAction(stringResource(R.string.common_delete), Icons.Outlined.DeleteOutline, SenkoActionKind.Destructive) {
                        model.confirmDeletePendingNote()
                    },
                ),
                onDismiss = { model.pendingDeleteNote = null },
            )
        }
        if (renaming) {
            var draft by remember { mutableStateOf(model.title) }
            val save = { model.title = draft.trim(); model.persistMeeting(); renaming = false }
            SenkoDialog(
                title = stringResource(R.string.voice_rename_meeting), text = null,
                actions = listOf(
                    SenkoDialogAction(stringResource(R.string.voice_cancel_title), Icons.Outlined.Close) { renaming = false },
                    SenkoDialogAction(stringResource(R.string.voice_save_title), Icons.Outlined.Check, SenkoActionKind.Primary) { save() },
                ),
                onDismiss = { renaming = false },
            ) { SenkoField(stringResource(R.string.voice_meeting_title), draft, { draft = it }) }
        }
        Column(Modifier.fillMaxSize().imePadding()) {
            VoiceTopBar(tabs.first { it.mode == tab }.label, back, backToNotes) { close ->
                val item: @Composable (Int, androidx.compose.ui.graphics.vector.ImageVector, Boolean, () -> Unit) -> Unit = { text, icon, enabled, action ->
                    SenkoMenuItem(stringResource(text), onClick = { close(); action() }, icon = icon, enabled = enabled)
                }
                when (tab) {
                    VoiceMode.TRANSLATE -> {
                        item(R.string.voice_swap_languages, Icons.Outlined.SwapHoriz, !model.running && !model.busy && !model.speaking) { model.swapLanguages() }
                        SenkoMenuItem(
                            stringResource(R.string.voice_play_translations),
                            onClick = { model.updatePlayTranslations(!model.playTranslations) },
                            icon = Icons.AutoMirrored.Outlined.VolumeUp,
                            trailing = SenkoMenuTrailing.Checkbox(model.playTranslations),
                        )
                        item(R.string.voice_copy_conversation, Icons.Outlined.ContentCopy, model.turns.isNotEmpty()) { clipboard.setText(AnnotatedString(model.conversationText())); model.note = copiedText }
                        item(R.string.voice_clear_conversation, Icons.Outlined.DeleteOutline, model.turns.isNotEmpty()) { confirmClear = true }
                    }
                    VoiceMode.MEETING -> {
                        val idle = !model.running && !model.busy && recognition == RecognitionState.IDLE
                        val archived = model.notePage == NotePage.ARCHIVE
                        item(R.string.voice_new_note, Icons.AutoMirrored.Outlined.NoteAdd, idle) {
                            if (model.transcript.isBlank()) model.newMeeting() else confirmNew = true
                        }
                        if (!archived) {
                            item(R.string.voice_edit_transcript, Icons.Outlined.Edit, idle && model.transcript.isNotBlank()) {
                                model.notePage = NotePage.REVIEW
                                model.showTranscript = true
                                notesEditing = true
                            }
                            item(R.string.voice_rename_meeting, Icons.Outlined.DriveFileRenameOutline, true) { renaming = true }
                        }
                        item(R.string.common_share, Icons.Outlined.IosShare, archived || model.transcript.isNotBlank(), share)
                        SenkoMenuDivider()
                        SenkoMenuItem(
                            stringResource(R.string.voice_delete_note),
                            onClick = { close(); model.requestDeleteCurrent() },
                            icon = Icons.Outlined.DeleteOutline,
                            enabled = idle && model.canDeleteCurrentNote,
                            tone = SenkoMenuTone.Destructive,
                        )
                    }
                    VoiceMode.ASSISTANT -> {
                        item(R.string.voice_copy_conversation, Icons.Outlined.ContentCopy, model.turns.isNotEmpty()) { clipboard.setText(AnnotatedString(model.conversationText())); model.note = copiedText }
                        item(R.string.voice_clear_conversation, Icons.Outlined.DeleteOutline, model.turns.isNotEmpty()) { confirmClear = true }
                    }
                }
            }

            Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                key(tab) {
                    when (tab) {
                        VoiceMode.TRANSLATE -> VoiceTranslateTab(model, translateLanguages, label, recognition, onMic, { translateTyping = it }) {
                            VoiceMessages(model, permissionDenied, onOpenSettings = {
                                context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}")))
                            })
                        }
                        VoiceMode.MEETING -> VoiceNotesTab(model, recognition, notesEditing,
                            onEdit = { notesEditing = it }, onRename = { renaming = true },
                            onMic = onMic, onShare = share, onShareEntry = shareEntry, onNew = { confirmNew = true },
                            language = label(model.firstLanguage), languages = spokenLanguages, label = label)
                        VoiceMode.ASSISTANT -> VoiceSenkoTab(model)
                    }
                }
            }

            // Messages, the language pill (Notes and Senko) and the mic, above the tab bar.
            Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (tab != VoiceMode.TRANSLATE) VoiceMessages(model, permissionDenied, onOpenSettings = {
                    context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}")))
                })
                if (!WindowInsets.isImeVisible && !translateTyping) {
                    var picking by remember { mutableStateOf(false) }
                    if (tab == VoiceMode.ASSISTANT) {
                        VoiceLanguagePill(TranslateLanguageLabel.forTag(model.firstLanguage).title, model.idle && !model.running, { picking = true }, stringResource(R.string.voice_first_language))
                        if (picking) VoiceLanguagePicker(model.firstLanguage, spokenLanguages, label, { model.setLanguage(SIDE_A, it); picking = false }, { picking = false })
                    }
                    if (tab == VoiceMode.ASSISTANT) Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                        VoiceMicButton(micState, levels, enabled = micState != MicState.BUSY || model.busy || model.speaking, onClick = onMic)
                    }
                    VoiceTabBar(tabs, tab, onSelect = { next ->
                        if (next != tab) { model.pause(); notesEditing = false; tab = next; prefs.tab = next }
                    }, Modifier.navigationBarsPadding().padding(horizontal = 24.dp).padding(bottom = 8.dp))
                }
            }
        }
      }
    }
}

/**
 * The microphone permission, the download prompt, a download running and errors, in that order of urgency, as banners
 * whose sentence wraps (the actions sit under it); notes ("Copied") pass as a passing note in the same place.
 */
/** How long a Voice note other than "Copied" stays (the in-place note held 3.5 s). */
private const val VoiceNoteMillis = 3_500L

@Composable
private fun VoiceMessages(model: VoiceWorkspaceModel, permissionDenied: Boolean, onOpenSettings: () -> Unit) {
    val downloading = model.translator?.downloading
    val notes = LocalSenkoPassingNotes.current
    val copied = stringResource(R.string.voice_copied)
    LaunchedEffect(model.note) {
        val note = model.note ?: return@LaunchedEffect
        // "Copied" passes at the note's own short time; every other Voice note stays 3.5 s, as it did in place.
        if (note == copied) notes.show(note, Icons.Outlined.Check)
        else notes.show(note, Icons.Outlined.Info, durationMillis = VoiceNoteMillis)
        model.note = null
    }
    VoiceMessageBanners(permissionDenied, model.consentLanguage, downloading, model.error, onOpenSettings,
        onAnswerDownload = model::answerDownload, onDismissError = { model.error = null })
    SenkoPassingNoteHost(notes)
}

/**
 * The one Voice banner that applies, most urgent first: microphone permission, the download question, a download
 * under way, an error. Stateless, so the debug VoicePlaygroundActivity can show each one with made-up text.
 */
@Composable
internal fun VoiceMessageBanners(
    permissionDenied: Boolean, consentLanguage: String?, downloading: String?, errorText: String?,
    onOpenSettings: () -> Unit, onAnswerDownload: (Boolean) -> Unit, onDismissError: () -> Unit,
) {
    val error = MaterialTheme.colorScheme.error
    when {
        permissionDenied -> VoiceMessageFrame {
            SenkoBanner(stringResource(R.string.voice_mic_permission),
                { Icon(Icons.Outlined.ErrorOutline, null, Modifier.size(SenkoIconSize.control), tint = error) },
                "voice.banner.permission", wrapLines = Int.MAX_VALUE) {
                SenkoActionButton(stringResource(R.string.voice_open_settings), Icons.Outlined.Settings, onOpenSettings,
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
            }
        }
        consentLanguage != null -> VoiceMessageFrame {
            SenkoBanner(stringResource(R.string.voice_download_language, languageName(consentLanguage)),
                { Icon(Icons.Outlined.Download, null, Modifier.size(SenkoIconSize.control)) },
                "voice.banner.download", wrapLines = Int.MAX_VALUE) {
                SenkoBannerAction(stringResource(R.string.voice_use_online), Icons.Outlined.Cloud, enabled = true,
                    tag = "voice.banner.download.online") { onAnswerDownload(false) }
                SenkoActionButton(stringResource(R.string.voice_download), Icons.Outlined.Download, { onAnswerDownload(true) },
                    size = SenkoActionSize.Compact)
            }
        }
        downloading != null -> VoiceMessageFrame {
            SenkoBanner(stringResource(R.string.voice_downloading_language, languageName(downloading)),
                { Icon(Icons.Outlined.Download, null, Modifier.size(SenkoIconSize.control)) },
                "voice.banner.downloading", wrapLines = Int.MAX_VALUE) {
                Box(Modifier.size(SenkoControl.hitArea), contentAlignment = Alignment.Center) { SenkoSpinner(size = SenkoControl.Spinner.small) }
            }
        }
        errorText != null -> VoiceMessageFrame {
            SenkoBanner(errorText,
                { Icon(Icons.Outlined.ErrorOutline, null, Modifier.size(SenkoIconSize.control), tint = error) },
                "voice.banner.error", wrapLines = Int.MAX_VALUE) {
                SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.common_close), onDismissError, selected = null)
            }
        }
    }
}

/** Keeps a Voice banner to a readable width with the screen's 16 dp gutter (the banner adds 4 dp of its own). */
@Composable
private fun VoiceMessageFrame(content: @Composable () -> Unit) {
    Box(Modifier.widthIn(max = 520.dp).fillMaxWidth().padding(horizontal = SenkoSpace.s12)) { content() }
}

private fun languageName(code: String) =
    Locale.forLanguageTag(code).getDisplayLanguage(Locale.getDefault()).replaceFirstChar { it.titlecase(Locale.getDefault()) }.ifBlank { code }
