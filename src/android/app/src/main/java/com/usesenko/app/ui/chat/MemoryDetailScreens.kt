package com.usesenko.app.ui.chat

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.data.repository.MemoryRepository.EntryMutationResult
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.theme.SenkoType
import kotlinx.coroutines.delay

private const val SAVED_PILL_MS = 1_500L

@Composable
internal fun MemoryActivityRow(record: MemoryToolRecord, open: () -> Unit) {
    Column(Modifier.testTag("memory.activity.${record.id}").fillMaxWidth().clickable(onClick = open).padding(14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(record.title, style = MaterialTheme.typography.bodyLarge)
        Text(stringResource(if (record.isWrite) R.string.memory_tool_saved_note else R.string.memory_tool_read_notes),
            style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.primary)
        if (record.preview.isNotEmpty()) Text(record.preview, maxLines = 2,
            style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace), color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** All detail kinds share the same editable body and selectable receipt output. */
@Composable
internal fun MemoryInspectorBody(body: String?, output: String?, keywords: String?, draft: String?,
                                 changeDraft: (String) -> Unit, savedGeneration: Int) {
    val mono = SenkoType.caption.copy(fontFamily = FontFamily.Monospace)
    Box(Modifier.fillMaxSize()) {
        if (draft != null) {
            MemoryDraftEditor(draft, changeDraft, mono)
        } else {
            MemoryReadView(body, output, keywords, mono)
        }
        MemorySavedPill(savedGeneration, Modifier.align(Alignment.BottomCenter).padding(12.dp))
    }
}

@Composable
private fun MemoryDraftEditor(draft: String, changeDraft: (String) -> Unit, mono: TextStyle) {
    val colors = MaterialTheme.colorScheme
    BasicTextField(
        value = draft,
        onValueChange = changeDraft,
        modifier = Modifier.fillMaxSize().padding(16.dp).testTag("memory.editor"),
        textStyle = mono.copy(color = colors.onSurface),
        cursorBrush = SolidColor(colors.primary),
    )
}

@Composable
private fun MemoryReadView(body: String?, output: String?, keywords: String?, mono: TextStyle) {
    val sectionLabel = MaterialTheme.typography.labelMedium
    SelectionContainer {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (!keywords.isNullOrEmpty()) Text(keywords, style = MaterialTheme.typography.titleSmall)
            body?.let { written ->
                if (output != null) Text(stringResource(R.string.memory_section_written_content), style = sectionLabel)
                val shown = if (written.isEmpty() && output == null) stringResource(R.string.memory_detail_empty) else written
                Text(shown, style = mono, modifier = Modifier.testTag("memory.body"))
            }
            output?.let { result ->
                if (body != null) Text(stringResource(R.string.memory_section_tool_result), style = sectionLabel)
                Text(result, style = mono, modifier = Modifier.testTag("memory.output"))
            }
        }
    }
}

/** Stays hidden for the generation it arrived with; each later one restarts the timer. */
@Composable
private fun MemorySavedPill(savedGeneration: Int, modifier: Modifier) {
    val arrivedWith = remember { savedGeneration }
    var showing by remember { mutableStateOf(false) }
    LaunchedEffect(savedGeneration) {
        if (savedGeneration == arrivedWith) return@LaunchedEffect
        showing = true
        delay(SAVED_PILL_MS)
        showing = false
    }
    if (!showing) return
    val colors = MaterialTheme.colorScheme
    Surface(modifier, shape = MaterialTheme.shapes.large, color = colors.inverseSurface, contentColor = colors.inverseOnSurface) {
        Text(stringResource(R.string.memory_save_toast), Modifier.padding(horizontal = 14.dp, vertical = 6.dp))
    }
}

@Composable
internal fun MemoryRevokeConfirmation(onDismiss: () -> Unit, confirm: () -> Unit) {
    val revoke = stringResource(R.string.memory_action_revoke)
    val cancel = stringResource(R.string.cancel)
    SenkoDialog(
        title = stringResource(R.string.memory_revoke_dialog_title),
        text = stringResource(R.string.memory_revoke_dialog_message),
        actions = listOf(
            SenkoDialogAction(cancel, Icons.Filled.Close, onClick = onDismiss),
            SenkoDialogAction(revoke, Icons.AutoMirrored.Filled.Undo, SenkoActionKind.Destructive, onClick = confirm),
        ),
        onDismiss = onDismiss,
    )
}

@Composable
internal fun MemoryMutationNotice(result: EntryMutationResult, dismiss: () -> Unit) {
    val context = LocalContext.current
    val message = when (result) {
        is EntryMutationResult.Success -> context.getString(R.string.memory_revoke_result_removed, result.dateStr)
        EntryMutationResult.NotFound -> context.getString(R.string.memory_revoke_result_not_found)
        is EntryMutationResult.IOError -> context.getString(R.string.memory_revoke_result_io_error, result.message)
    }
    // The result is the whole message, so it takes the title line.
    SenkoDialog(
        title = message,
        text = null,
        actions = listOf(SenkoDialogAction(stringResource(R.string.ok), Icons.Filled.Check, SenkoActionKind.Primary, onClick = dismiss)),
        onDismiss = dismiss,
    )
}
