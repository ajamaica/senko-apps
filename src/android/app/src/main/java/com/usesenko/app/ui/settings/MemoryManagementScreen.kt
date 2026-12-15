package com.usesenko.app.ui.settings

import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoIconButton
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.data.MemoryGlobalPrefs
import com.usesenko.app.data.repository.MemoryRepository
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.direction.withContentDirection
import com.usesenko.app.ui.settings.kit.*
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import androidx.compose.material.icons.outlined.Close
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * The memory folder as Settings shows it. Every file call happens on [io], so the
 * suspend operations are safe to call from Main; state only changes on the caller's context.
 */
internal class MemorySettingsState(
    private val list: () -> List<MemoryRepository.MemoryFileInfo>,
    private val delete: (String) -> Boolean,
    initialEnabled: Boolean,
    private val io: CoroutineContext = Dispatchers.IO,
    private val persistDefault: (Boolean) -> Unit,
) {
    var files by mutableStateOf(emptyList<MemoryRepository.MemoryFileInfo>())
        private set
    var isLoading by mutableStateOf(true)
        private set
    var isDeleting by mutableStateOf(false)
        private set
    var pendingDelete by mutableStateOf<String?>(null)
    var enabled by mutableStateOf(initialEnabled)
        private set
    val isBusy: Boolean get() = isLoading || isDeleting

    /** Moves on each load and delete; a listing published under an old value would be stale. */
    private var listing = 0

    fun setDefault(value: Boolean) {
        persistDefault(value)
        enabled = value
    }

    suspend fun load() {
        val ticket = ++listing
        isLoading = true
        val listed = try {
            withContext(io) { list() }
        } catch (stop: CancellationException) {
            throw stop
        } catch (_: Exception) {
            null
        }
        if (ticket != listing) return
        listed?.let { files = it }
        isLoading = false
    }

    fun requestDelete(name: String) {
        if (isBusy || name == "GLOBAL.md") return
        if (files.any { it.name == name && !it.isGlobal }) pendingDelete = name
    }

    /** Clears the request first, so a second tap has nothing left to delete. */
    suspend fun confirmDelete() {
        val name = pendingDelete ?: return
        pendingDelete = null
        if (name == "GLOBAL.md") return
        isDeleting = true
        listing++
        try {
            // Confirmed by the user, so leaving the screen must not drop it.
            withContext(io + NonCancellable) { deleteQuietly(name) }
            load()
        } finally {
            isDeleting = false
        }
    }

    /** A failed delete leaves the file in place, and the reload that follows keeps showing it. */
    private fun deleteQuietly(name: String) {
        try {
            delete(name)
        } catch (stop: CancellationException) {
            throw stop
        } catch (_: Exception) {
        }
    }
}

/**
 * One memory file open for editing. The draft is empty until [load] finishes, so nothing may
 * save before [isLoaded]: an early save would replace the file with that empty draft.
 */
internal class MemorySettingsEditor(
    private val name: String,
    private val read: (String) -> String,
    private val write: (String, String) -> Unit,
    private val io: CoroutineContext = Dispatchers.IO,
) {
    private var baseline = ""
    private var reading = 0
    var draft by mutableStateOf("")
    var error by mutableStateOf<String?>(null)
        private set
    var isLoaded by mutableStateOf(false)
        private set
    var isSaving by mutableStateOf(false)
        private set
    val isDirty: Boolean get() = draft != baseline
    val canSave: Boolean get() = isLoaded && !isSaving

    suspend fun load() {
        if (isLoaded) return
        val ticket = ++reading
        try {
            val text = withContext(io) { read(name) }
            if (ticket != reading) return
            baseline = text
            draft = text
            error = null
            isLoaded = true
        } catch (stop: CancellationException) {
            throw stop
        } catch (failure: Exception) {
            if (ticket == reading) error = failure.message ?: failure.toString()
        }
    }

    /** True only when the write landed and the caller is still there to hear about it. */
    suspend fun save(): Boolean {
        if (!canSave) return false
        val text = draft
        isSaving = true
        return try {
            withContext(io + NonCancellable) { write(name, text) }
            baseline = text
            error = null
            currentCoroutineContext().ensureActive()
            true
        } catch (stop: CancellationException) {
            throw stop
        } catch (failure: Exception) {
            error = failure.message ?: failure.toString()
            false
        } finally {
            isSaving = false
        }
    }
}

@Composable
fun MemoryManagementScreen(
    memoryRepository: MemoryRepository,
    onBack: () -> Unit,
    onFileClick: (fileName: String, isGlobal: Boolean) -> Unit = { _, _ -> },
) {
    val context = LocalContext.current
    val state = remember(memoryRepository) {
        MemorySettingsState(memoryRepository::listAllFiles, memoryRepository::deleteFile,
            MemoryGlobalPrefs.isGlobalEnabled(context)) { MemoryGlobalPrefs.setGlobalEnabled(context, it) }
    }
    MemorySettingsContent(state, onBack, onFileClick)
}

@Composable
internal fun MemorySettingsContent(
    state: MemorySettingsState,
    onBack: () -> Unit,
    onFileClick: (String, Boolean) -> Unit,
) {
    val scope = rememberCoroutineScope()
    LaunchedEffect(state) { state.load() }
    SettingsPage(title = stringResource(R.string.memory_title), onBack = onBack) {
        SettingsGroup(
            header = stringResource(R.string.settings_memory_global_header),
            footer = stringResource(R.string.settings_memory_global_footer),
        ) {
            SwitchRow(
                title = stringResource(R.string.settings_memory_global_enabled_title),
                checked = state.enabled,
                onCheckedChange = state::setDefault,
            )
        }
        SettingsGroup(
            header = stringResource(R.string.memory_section_files),
            footer = stringResource(R.string.memory_section_footer),
        ) {
            if (state.files.isEmpty() && state.isLoading) {
                Box(Modifier.fillMaxWidth().padding(vertical = 24.dp).testTag("memory.loading"),
                    contentAlignment = Alignment.Center) { SenkoSpinner() }
            }
            state.files.forEach { file ->
                MemoryFileRow(
                    file = file,
                    enabled = !state.isBusy,
                    onOpen = { onFileClick(file.name, file.isGlobal) },
                    onDelete = { state.requestDelete(file.name) },
                )
            }
        }
    }
    state.pendingDelete?.let { name ->
        SenkoDialog(
            title = stringResource(R.string.memory_delete_confirm_title, name),
            text = stringResource(R.string.memory_delete_confirm_text),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { state.pendingDelete = null }),
                SenkoDialogAction(stringResource(R.string.common_delete), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = { scope.launch { state.confirmDelete() } }),
            ),
            onDismiss = { state.pendingDelete = null },
        )
    }
}

@Composable
private fun MemoryFileRow(
    file: MemoryRepository.MemoryFileInfo,
    enabled: Boolean,
    onOpen: () -> Unit,
    onDelete: () -> Unit,
) {
    val emptyGlobal = file.isGlobal && file.fileSize == "0 B"
    Row(
        modifier = Modifier.fillMaxWidth().heightIn(min = SettingsMetrics.RowMinHeight)
            .testTag("memory.file.${file.name}")
            .clickable(enabled = enabled, onClick = onOpen)
            .padding(horizontal = SettingsMetrics.RowHorizontalPadding,
                vertical = SettingsMetrics.RowVerticalPadding),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            // The file name and its preview are content: each reads in its own direction (the empty-file hint is chrome).
            Text(file.name, style = MaterialTheme.typography.bodyLarge.withContentDirection())
            Text(listOf(file.fileSize, file.modifiedDate).filter { it.isNotBlank() }.joinToString(" · "),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            val preview = if (emptyGlobal) stringResource(R.string.memory_settings_empty_global) else file.preview
            if (preview.isNotBlank()) Text(preview,
                style = MaterialTheme.typography.bodySmall.let { if (emptyGlobal) it else it.withContentDirection() },
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = if (emptyGlobal) Int.MAX_VALUE else 1,
                overflow = TextOverflow.Ellipsis)
        }
        if (!file.isGlobal) SenkoIconButton(Icons.Outlined.Delete, stringResource(R.string.common_delete), onDelete, selected = null, enabled = enabled, tone = SenkoIconTone.Error, modifier = Modifier.testTag("memory.delete.${file.name}"))
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.control))
    }
}

@Composable
fun MemoryFileEditScreen(
    fileName: String,
    isGlobal: Boolean,
    memoryRepository: MemoryRepository,
    onBack: () -> Unit,
) {
    val editor = remember(fileName, memoryRepository) {
        MemorySettingsEditor(fileName, memoryRepository::readFileForEdit, memoryRepository::saveFile)
    }
    // The editor confirms a save with a passing note on its own page.
    MemorySettingsEditorContent(fileName, isGlobal, editor, onBack) {}
}

@Composable
internal fun MemorySettingsEditorContent(
    fileName: String,
    isGlobal: Boolean,
    editor: MemorySettingsEditor,
    onBack: () -> Unit,
    onSaved: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    val notes = rememberSenkoPassingNoteState()
    val saved = stringResource(R.string.memory_save_toast)
    LaunchedEffect(editor) { editor.load() }
    SettingsPage(title = fileName, onBack = onBack, scrollable = false, notes = notes, actions = {
        // Save stays available for unchanged text, paste and IME input once the file has loaded.
        SenkoActionButton(stringResource(R.string.common_save), Icons.Outlined.Check, onClick = { scope.launch { if (editor.save()) { notes.show(saved, Icons.Outlined.Check); onSaved() } } }, size = SenkoActionSize.Compact, enabled = editor.canSave, modifier = Modifier.testTag("memory.save"))
    }) {
        Spacer(Modifier.height(8.dp))
        if (isGlobal) SettingsPageText(stringResource(R.string.memory_global_footer))
        editor.error?.let {
            Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error,
                modifier = Modifier.padding(horizontal = SettingsMetrics.PageGutter).testTag("memory.saveError"))
        }
        if (!editor.isLoaded && editor.error == null) {
            SenkoSpinner(modifier = Modifier.padding(horizontal = SettingsMetrics.PageGutter)
                .testTag("memory.editorLoading"))
        }
        SenkoField(
            label = fileName,
            value = editor.draft,
            onValueChange = { editor.draft = it },
            singleLine = false,
            enabled = editor.isLoaded,
            textStyle = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
            placeholder = if (editor.isLoaded) stringResource(R.string.memory_editor_placeholder) else "",
            modifier = Modifier.weight(1f).padding(horizontal = SettingsMetrics.PageGutter)
                .testTag("memory.editor"),
            showsLabel = false,
            fillsHeight = true,
        )
        Spacer(Modifier.height(16.dp))
    }
}
