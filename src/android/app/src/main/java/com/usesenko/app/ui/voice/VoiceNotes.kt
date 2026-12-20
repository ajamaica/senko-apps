package com.usesenko.app.ui.voice

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import com.usesenko.app.R
import com.usesenko.app.speech.RecognitionState
import com.usesenko.app.speech.SpeechRecognitionManager
import com.usesenko.app.ui.chat.AudioWaveformView
import com.usesenko.app.ui.components.*
import com.usesenko.app.ui.markdown.MarkdownText
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import java.text.DateFormat
import java.util.Date
import java.util.Locale

@Composable
internal fun VoiceNotesTab(
    model: VoiceWorkspaceModel, recognition: RecognitionState, editing: Boolean,
    onEdit: (Boolean) -> Unit, onRename: () -> Unit, onMic: () -> Unit,
    onShare: () -> Unit, onShareEntry: (VoiceArchiveEntry) -> Unit, onNew: () -> Unit,
    language: String, languages: List<String>, label: (String) -> String,
) {
    val idle = !model.busy && !model.running && recognition == RecognitionState.IDLE
    var picking by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { if (model.notePage == NotePage.LIBRARY) model.showLibrary() }
    Column(Modifier.fillMaxSize().padding(horizontal = SenkoSpace.s20, vertical = SenkoSpace.s8),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(SenkoSpace.s10)) {
        when (model.notePage) {
            NotePage.LIBRARY -> {
                NoteLibrary(model, idle, onShareEntry, Modifier.weight(1f))
                if (model.hasDraft) {
                    SenkoActionButton(stringResource(R.string.voice_continue_draft), Icons.Outlined.Edit, {
                        model.notePage = NotePage.REVIEW
                        model.showTranscript = true
                    }, fillWidth = true)
                } else {
                    VoiceLanguagePill(language, idle, { picking = true }, stringResource(R.string.voice_first_language))
                    NoteHint(stringResource(R.string.voice_meeting_notice))
                    SenkoActionButton(stringResource(R.string.voice_record_note), Icons.Outlined.Mic, onMic,
                        enabled = idle, fillWidth = true, modifier = Modifier.testTag("voice.mic"))
                }
            }
            NotePage.CAPTURE -> {
                val seconds = model.elapsedSeconds
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    val state = stringResource(if (model.running) R.string.voice_recording_now else R.string.voice_recording_paused)
                    Text(state + "  " + String.format(Locale.getDefault(), "%02d:%02d", seconds / 60, seconds % 60),
                        style = MaterialTheme.typography.labelLarge, color = VoiceColors.accent)
                    Spacer(Modifier.width(SenkoSpace.s12))
                    NoteTitle(model.title.ifBlank { stringResource(R.string.voice_add_title) }, onRename, Modifier.weight(1f), true)
                }
                val levels by SpeechRecognitionManager.audioLevels.collectAsState()
                AudioWaveformView(levels, barColor = VoiceColors.accent)
                Box(Modifier.weight(1f)) { MeetingKaraokeTranscript(model.transcript, model.liveTranscript, model.running) }
                if (model.running) NoteHint(stringResource(R.string.voice_meeting_notice))
                else VoiceLanguagePill(language, idle, { picking = true }, stringResource(R.string.voice_first_language))
                Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                    SenkoActionButton(stringResource(if (model.running) R.string.media_pause else R.string.resume_action),
                        if (model.running) Icons.Outlined.Pause else Icons.Outlined.Mic, onMic, SenkoActionKind.Secondary,
                        enabled = model.running || idle, fillWidth = true, modifier = Modifier.weight(1f).testTag("voice.mic"))
                    SenkoActionButton(stringResource(R.string.voice_finish), Icons.Outlined.Stop, {
                        model.pause()
                        model.notePage = NotePage.REVIEW
                        model.showTranscript = true
                    }, fillWidth = true, modifier = Modifier.weight(1f).testTag("voice.stop"))
                }
            }
            NotePage.REVIEW, NotePage.ARCHIVE -> {
                NoteReview(model, idle, onRename, onEdit, onShare, onNew, onMic)
            }
        }
    }
    if (picking) VoiceLanguagePicker(model.firstLanguage, languages, label,
        { model.setLanguage(SIDE_A, it); picking = false }, { picking = false })
    if (editing) {
        var draft by remember { mutableStateOf(model.transcript) }
        SenkoSheetScaffold(stringResource(R.string.voice_edit_transcript), "voice.edit.close", { onEdit(false) },
            footer = {
                SenkoActionButton(stringResource(R.string.voice_save_title), Icons.Outlined.Check, {
                    model.transcript = draft.trim()
                    model.persistMeeting()
                    onEdit(false)
                }, enabled = draft.isNotBlank(), fillWidth = true, modifier = Modifier.testTag("voice.edit.save"))
            }) {
            SenkoField(stringResource(R.string.voice_transcript), draft, { draft = it },
                singleLine = false, minLines = 3, maxLines = 9, showsLabel = false, testTag = "voice.edit.input")
        }
    }
}

@Composable
private fun NoteHint(text: String) {
    Text(text, style = MaterialTheme.typography.bodySmall, color = VoiceColors.secondary, textAlign = TextAlign.Center)
}

@Composable
private fun NoteTitle(title: String, onRename: (() -> Unit)?, modifier: Modifier, compact: Boolean = false) {
    Row(modifier.heightIn(min = SenkoControl.hitArea)
        .then(if (onRename != null) Modifier.clickable(role = Role.Button, onClick = onRename) else Modifier)
        .testTag("voice.meetingTitle"), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s6, if (compact) Alignment.End else Alignment.Start)) {
        Text(title, style = if (compact) MaterialTheme.typography.labelLarge else MaterialTheme.typography.titleLarge,
            maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
        if (onRename != null) Icon(Icons.Outlined.Edit, stringResource(R.string.voice_rename_meeting),
            Modifier.size(SenkoIconSize.inline), tint = VoiceColors.secondary)
    }
}

@Composable
private fun NoteLibrary(model: VoiceWorkspaceModel, idle: Boolean, onShareEntry: (VoiceArchiveEntry) -> Unit, modifier: Modifier) {
    if (model.recent.isEmpty() && !model.hasDraft) {
        Column(modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = SenkoSpace.s16),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(SenkoSpace.s14, Alignment.CenterVertically)) {
            Icon(Icons.Outlined.Description, null, Modifier.size(SenkoIconSize.hero), tint = VoiceColors.accent)
            Text(stringResource(R.string.voice_capture_thought), style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold,
                textAlign = TextAlign.Center)
            Text(stringResource(R.string.voice_notes_empty_body), style = MaterialTheme.typography.bodyLarge,
                textAlign = TextAlign.Center, color = VoiceColors.secondary)
        }
        return
    }
    var browse by remember { mutableStateOf(false) }
    if (browse) {
        SenkoSheetScaffold(stringResource(R.string.voice_files), "voice.files.close", { browse = false }) {
            NoteHint(stringResource(R.string.voice_archive_hint))
            for (entry in model.recent) {
                NoteRow(
                    title = entry.title,
                    preview = entry.preview,
                    detail = DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date(entry.modified)),
                    onShare = { onShareEntry(entry) },
                    canDelete = idle,
                    onDelete = { model.requestDelete(VoiceWorkspaceModel.PendingNoteDelete.Archived(entry)) },
                ) {
                    browse = false
                    model.readNote(entry)
                }
            }
        }
    }
    LazyColumn(modifier.fillMaxWidth()) {
        item {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.voice_recent), style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold,
                    modifier = Modifier.weight(1f).padding(vertical = SenkoSpace.s12))
                if (model.recent.isNotEmpty()) SenkoIconButton(Icons.Outlined.FolderOpen,
                    stringResource(R.string.memory_section_files), { browse = true }, modifier = Modifier.testTag("voice.files"))
            }
        }
        if (model.hasDraft) item {
            NoteRow(
                title = model.title.ifBlank { stringResource(R.string.voice_new_note) },
                preview = model.transcript,
                detail = stringResource(R.string.voice_current_draft),
                onShare = null,
                canDelete = idle,
                onDelete = { model.requestDelete(VoiceWorkspaceModel.PendingNoteDelete.CurrentDraft) },
            ) {
                model.notePage = NotePage.REVIEW
                model.showTranscript = true
            }
        }
        items(model.recent.take(5), key = { it.file.path }) { entry ->
            NoteRow(
                title = entry.title,
                preview = entry.preview,
                detail = DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date(entry.modified)),
                onShare = { onShareEntry(entry) },
                canDelete = idle,
                onDelete = { model.requestDelete(VoiceWorkspaceModel.PendingNoteDelete.Archived(entry)) },
            ) {
                model.readNote(entry)
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun NoteRow(
    title: String,
    preview: String,
    detail: String,
    onShare: (() -> Unit)?,
    canDelete: Boolean,
    onDelete: () -> Unit,
    onClick: () -> Unit,
) {
    var menu by remember { mutableStateOf(false) }
    val moreLabel = stringResource(R.string.voice_more_for, title)
    val hasMenu = onShare != null || canDelete
    Row(
        Modifier.fillMaxWidth()
            .combinedClickable(role = Role.Button, onClick = onClick, onLongClickLabel = moreLabel, onLongClick = { if (hasMenu) menu = true })
            .padding(vertical = SenkoSpace.s12),
        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Outlined.GraphicEq, null, Modifier.size(SenkoIconSize.large), tint = VoiceColors.accent)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
            Text(title, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(preview, style = MaterialTheme.typography.bodyMedium, color = VoiceColors.secondary,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            NoteHint(detail)
        }
        Box {
            SenkoCircleButton(Icons.Outlined.MoreHoriz, moreLabel, { menu = true }, enabled = hasMenu)
            SenkoMenu(menu, { menu = false }, alignEnd = true) {
                if (onShare != null) {
                    SenkoMenuItem(
                        stringResource(R.string.common_share),
                        onClick = { menu = false; onShare() },
                        icon = Icons.Outlined.IosShare,
                    )
                    SenkoMenuDivider()
                }
                SenkoMenuItem(
                    stringResource(R.string.common_delete),
                    onClick = { menu = false; onDelete() },
                    icon = Icons.Outlined.DeleteOutline,
                    enabled = canDelete,
                    tone = SenkoMenuTone.Destructive,
                )
            }
        }
    }
    HorizontalDivider(color = VoiceColors.line)
}

@Composable
private fun ColumnScope.NoteReview(model: VoiceWorkspaceModel, idle: Boolean, onRename: () -> Unit,
    onEdit: (Boolean) -> Unit, onShare: () -> Unit, onNew: () -> Unit, onMic: () -> Unit) {
    val archive = model.archived
    val notes = archive?.notes ?: model.notes
    val transcript = archive?.transcript ?: model.transcript
    val saved = archive != null || model.savedFile != null
    NoteTitle(archive?.title ?: model.title.ifBlank { stringResource(R.string.voice_new_note) },
        if (archive == null) onRename else null, Modifier.fillMaxWidth())
    Text(stringResource(if (saved) R.string.voice_saved else R.string.voice_draft_saved),
        Modifier.fillMaxWidth(), style = MaterialTheme.typography.bodySmall, color = VoiceColors.secondary)
    if (notes.isNotBlank()) {
        SenkoSegmented(listOf(false to stringResource(R.string.voice_summary), true to stringResource(R.string.voice_transcript)),
            model.showTranscript, { model.showTranscript = it })
    }
    val showText = model.showTranscript || notes.isBlank()
    if (showText && archive == null) Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.voice_transcript), Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
        SenkoIconButton(Icons.Outlined.Edit, stringResource(R.string.voice_edit_transcript), { onEdit(true) },
            enabled = idle, modifier = Modifier.testTag("voice.edit"))
    }
    Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState())) {
        SelectionContainer {
            if (showText) Text(transcript, style = MaterialTheme.typography.bodyLarge)
            else MarkdownText(markdown = notes)
        }
    }
    when {
        model.busy -> {
            NoteHint(stringResource(R.string.voice_creating_notes))
            SenkoActionButton(stringResource(R.string.common_cancel), Icons.Outlined.Close, model::stop,
                kind = SenkoActionKind.Secondary, fillWidth = true)
        }
        archive != null || !showText -> Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            SenkoActionButton(stringResource(R.string.common_share), Icons.Outlined.IosShare, onShare,
                kind = SenkoActionKind.Secondary, fillWidth = true, modifier = Modifier.weight(1f))
            if (archive == null) {
                SenkoActionButton(stringResource(R.string.voice_new_note), Icons.Outlined.Add,
                    onNew, fillWidth = true, modifier = Modifier.weight(1f))
            }
        }
        else -> Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            SenkoActionButton(stringResource(R.string.resume_action), Icons.Outlined.Mic, onMic, SenkoActionKind.Secondary,
                enabled = idle, modifier = Modifier.testTag("voice.mic"))
            SenkoActionButton(stringResource(if (notes.isBlank()) R.string.voice_create_notes else R.string.voice_update_notes),
                Icons.Outlined.Checklist, model::createNotes, enabled = idle && transcript.isNotBlank(),
                fillWidth = true, modifier = Modifier.weight(1f).testTag("voice.createNotes"))
        }
    }
}
