package com.usesenko.app.ui.chat

import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoIconButton
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Edit
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.agent.SoulStore
import com.usesenko.app.data.repository.MemoryRepository
import com.usesenko.app.data.repository.MemoryRepository.EntryMutationResult
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.ValueRow

@Composable
fun SessionMemorySheet(
    memoryRepository: MemoryRepository,
    toolRecords: List<MemoryToolRecord>,
    onDismiss: () -> Unit,
    onRevokeRecord: (MemoryToolRecord) -> EntryMutationResult,
    onSaveRecord: (MemoryToolRecord, String) -> EntryMutationResult,
) {
    val context = LocalContext.current
    MemoryInspectorSheet(
        read = memoryRepository::readFile,
        saveFile = { name, body ->
            memoryRepository.saveFile(name, body)
            if (name == "SOUL.md") SoulStore.refreshCache(context)
        },
        toolRecords = toolRecords, onDismiss = onDismiss,
        onRevokeRecord = onRevokeRecord, onSaveRecord = onSaveRecord,
    )
}

@Composable
internal fun MemoryInspectorSheet(
    read: (String) -> String,
    saveFile: (String, String) -> Unit,
    toolRecords: List<MemoryToolRecord>,
    onDismiss: () -> Unit,
    onRevokeRecord: (MemoryToolRecord) -> EntryMutationResult,
    onSaveRecord: (MemoryToolRecord, String) -> EntryMutationResult,
) {
    var state by remember { mutableStateOf(MemoryInspectorState()) }
    var confirmingRevoke by remember { mutableStateOf(false) }
    var notice by remember { mutableStateOf<EntryMutationResult?>(null) }
    val file = (state.selection as? MemoryInspectorState.Selection.File)?.value
    val record = state.record(toolRecords)

    // External revocations may remove the selected record while the sheet is open.
    LaunchedEffect(state.selection, toolRecords) {
        if (state.selection is MemoryInspectorState.Selection.Activity && record == null) state = state.copy(selection = null, draft = null)
    }

    fun saveDraft() {
        val text = state.draft ?: return
        try {
            val outcome = if (file != null) {
                saveFile(file.name, text)
                EntryMutationResult.Success(file.name)
            } else {
                state.record(toolRecords)?.let { onSaveRecord(it, text) } ?: EntryMutationResult.NotFound
            }
            // Anything but success leaves the draft in place, so the text survives the error.
            if (outcome is EntryMutationResult.Success) state = state.saved() else notice = outcome
        } catch (error: Exception) {
            notice = EntryMutationResult.IOError(error.message.orEmpty())
        }
    }

    fun revokeSelected() {
        confirmingRevoke = false
        // Read again: the record may have changed since the dialog opened.
        val latest = state.record(toolRecords)
        val outcome = try {
            latest?.let(onRevokeRecord) ?: EntryMutationResult.NotFound
        } catch (error: Exception) {
            EntryMutationResult.IOError(error.message.orEmpty())
        }
        notice = outcome
        if (outcome is EntryMutationResult.Success) state = state.copy(selection = null, draft = null)
    }

    StandardChatSheet(
        title = file?.name ?: record?.title ?: stringResource(R.string.session_memory_title),
        onDismiss = onDismiss,
        leadingAction = if (state.selection == null) null else {
            { MemoryBackAction { state = state.back() } }
        },
    ) {
        if (state.selection == null) {
            MemoryListPage(
                read = read,
                savedGeneration = state.savedGeneration,
                toolRecords = toolRecords,
                openFile = { state = state.copy(selection = MemoryInspectorState.Selection.File(it), draft = null) },
                openRecord = { state = state.copy(selection = MemoryInspectorState.Selection.Activity(it.id), draft = null) },
            )
        } else {
            MemoryDetailPage(
                file = file,
                record = record,
                draft = state.draft,
                savedGeneration = state.savedGeneration,
                beginEdit = { state = state.begin(toolRecords) },
                changeDraft = { state = state.copy(draft = it) },
                save = ::saveDraft,
                askToRevoke = { confirmingRevoke = true },
            )
        }
    }
    if (confirmingRevoke) MemoryRevokeConfirmation(onDismiss = { confirmingRevoke = false }, confirm = ::revokeSelected)
    notice?.let { MemoryMutationNotice(it) { notice = null } }
}

@Composable
private fun MemoryBackAction(goBack: () -> Unit) {
    SenkoIconButton(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.memory_action_back), goBack, selected = null, modifier = Modifier.testTag("memory.back"))
}

@Composable
private fun MemoryListPage(
    read: (String) -> String,
    savedGeneration: Int,
    toolRecords: List<MemoryToolRecord>,
    openFile: (MemoryContextFile) -> Unit,
    openRecord: (MemoryToolRecord) -> Unit,
) {
    // This page leaves composition behind a detail page, so coming back reads afresh.
    val files = remember(savedGeneration) { memoryContextFiles(read) }
    LazyColumn(Modifier.fillMaxSize()) {
        item {
            SettingsGroup(header = stringResource(R.string.memory_section_auto_injected), footer = stringResource(R.string.memory_section_auto_injected_footer)) {
                files.forEach { file ->
                    ValueRow(modifier = Modifier.testTag("memory.file.${file.name}"), title = memoryFileTitle(file), value = memoryFileSummary(file), onClick = { openFile(file) })
                }
            }
        }
        if (toolRecords.isNotEmpty()) item {
            SettingsGroup(header = stringResource(R.string.memory_section_tool_activity), footer = stringResource(R.string.memory_section_tool_activity_footer)) {
                toolRecords.forEach { activity -> MemoryActivityRow(activity) { openRecord(activity) } }
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

@Composable
private fun MemoryDetailPage(
    file: MemoryContextFile?,
    record: MemoryToolRecord?,
    draft: String?,
    savedGeneration: Int,
    beginEdit: () -> Unit,
    changeDraft: (String) -> Unit,
    save: () -> Unit,
    askToRevoke: () -> Unit,
) {
    val revocable = record?.isWrite == true && record.writtenContent != null
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), horizontalArrangement = Arrangement.End) {
            when {
                file == null && !revocable -> Unit
                draft == null -> SenkoIconButton(Icons.Filled.Edit, stringResource(R.string.memory_action_edit), beginEdit, selected = null, modifier = Modifier.testTag("memory.edit"))
                else -> SenkoActionButton(
                    stringResource(R.string.memory_action_save), Icons.Filled.Check, save,
                    size = SenkoActionSize.Compact, modifier = Modifier.testTag("memory.save"),
                )
            }
            if (revocable && draft == null) {
                SenkoIconButton(Icons.AutoMirrored.Filled.Undo, stringResource(R.string.memory_action_revoke), askToRevoke, selected = null, tone = SenkoIconTone.Error, modifier = Modifier.testTag("memory.revoke"))
            }
        }
        MemoryInspectorBody(
            body = file?.text ?: record?.writtenContent,
            output = record?.output,
            keywords = record?.keywords,
            draft = draft,
            changeDraft = changeDraft,
            savedGeneration = savedGeneration,
        )
    }
}

@Composable
private fun memoryFileTitle(file: MemoryContextFile): String = when (file.name) {
    "SOUL.md" -> stringResource(R.string.settings_assistant_identity)
    "GLOBAL.md" -> stringResource(R.string.memory_saved_preferences)
    else -> stringResource(if (file.daysAgo == 0) R.string.time_today else R.string.time_yesterday) + " — " + file.name
}

@Composable
private fun memoryFileSummary(file: MemoryContextFile): String {
    val context = LocalContext.current
    if (file.lines == 0) return stringResource(R.string.memory_file_empty)
    return if (file.available < file.lines) context.resources.getQuantityString(R.plurals.memory_lines_available_partial, file.lines, file.available, file.lines)
        else context.resources.getQuantityString(R.plurals.memory_lines_available, file.lines, file.lines)
}
