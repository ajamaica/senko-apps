package com.usesenko.app.ui.settings

import android.content.Context
import android.text.format.Formatter
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material.icons.outlined.DeleteSweep
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Storage
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.data.db.ChatDao
import com.usesenko.app.data.db.ChatSessionEntity
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.ValueRow
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.isActive
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.NoSuchFileException
import java.nio.file.attribute.BasicFileAttributes
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Check
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoControl

internal data class ChatFiles(val workspace: Long = 0, val media: Long = 0) {
    val total: Long get() = workspace + media
}
internal data class ChatStorage(val id: String, val title: String?, val files: ChatFiles) {
    val total: Long get() = files.total
}
internal data class StorageOverview(
    val environment: Long,
    val database: Long,
    val chats: List<ChatStorage>,
    val incomplete: Boolean,
)
internal data class StorageResult(val files: ChatFiles, val incomplete: Boolean)

/** Keeps the last measurement while this navigation entry's composition is offscreen. */
internal class StorageOverviewState : ViewModel() {
    var overview by mutableStateOf<StorageOverview?>(null)
}

/** Concrete chat-file owner. Runtime/database roots are measured, never deleted. */
internal class ChatFileStorage(
    private val sessions: File,
    private val media: File,
    private val environments: List<File>,
    private val database: File,
    private val remove: (File) -> Boolean = { it.delete() },
) {
    fun workspace(id: String): File {
        require(id.isNotEmpty() && id != "." && id != ".." && '/' !in id && '\u0000' !in id)
        return File(sessions, id)
    }

    private fun walk(root: File, visit: (File, BasicFileAttributes) -> Boolean): Boolean {
        val attributes = try {
            Files.readAttributes(root.toPath(), BasicFileAttributes::class.java, NOFOLLOW_LINKS)
        } catch (_: NoSuchFileException) { return true }
        catch (_: IOException) { return false }
        if (attributes.isSymbolicLink || !visit(root, attributes) || !attributes.isDirectory) return true
        val children = root.listFiles() ?: return false
        var complete = true
        children.forEach { if (!walk(it, visit)) complete = false }
        return complete
    }

    private fun size(root: File): Pair<Long, Boolean> {
        var bytes = 0L
        val complete = walk(root) { _, entry ->
            if (entry.isRegularFile) bytes += entry.size()
            true
        }
        return bytes to complete
    }

    private fun workspaceSize(id: String): Pair<Long, Boolean> =
        if (Files.isSymbolicLink(sessions.toPath())) 0L to true else size(workspace(id))

    // Attribution deliberately uses only a file's immediate parent, not its ancestors.
    private fun mediaSizes(ids: Set<String>): Pair<Map<String, Long>, Boolean> {
        val sizes = mutableMapOf<String, Long>()
        val complete = walk(media) { file, entry ->
            val id = file.parentFile?.name
            if (entry.isRegularFile && id in ids) sizes[id!!] = (sizes[id] ?: 0) + entry.size()
            true
        }
        return sizes to complete
    }

    fun measure(chats: List<Pair<String, String?>>): StorageOverview {
        val mediaResult = mediaSizes(chats.map { it.first }.toSet())
        var complete = mediaResult.second
        val rows = chats.map { (id, title) ->
            val measured = workspaceSize(id)
            complete = measured.second && complete
            ChatStorage(id, title, ChatFiles(measured.first, mediaResult.first[id] ?: 0))
        }.sortedByDescending { it.total }
        val environment = environments.sumOf {
            val measured = size(it)
            complete = measured.second && complete
            measured.first
        }
        // Android includes both SQLite sidecars; iOS intentionally does not.
        val databaseBytes = listOf(database, File(database.path + "-wal"), File(database.path + "-shm")).sumOf {
            val measured = size(it)
            complete = measured.second && complete
            measured.first
        }
        return StorageOverview(environment, databaseBytes, rows, !complete)
    }

    fun measureSession(id: String): StorageResult {
        val workspace = workspaceSize(id)
        val media = mediaSizes(setOf(id))
        return StorageResult(ChatFiles(workspace.first, media.first[id] ?: 0), !workspace.second || !media.second)
    }

    // One lstat decides everything, so a link is removed as a link even if it
    // is swapped in after the walk began. A file another writer removed first
    // counts as gone rather than as a failed delete.
    private fun removeTree(file: File): Boolean {
        val path = file.toPath()
        try {
            val attributes = try {
                Files.readAttributes(path, BasicFileAttributes::class.java, NOFOLLOW_LINKS)
            } catch (_: NoSuchFileException) { return true }
            catch (_: IOException) { return false }
            if (attributes.isDirectory) {
                val children = file.listFiles() ?: return !Files.exists(path, NOFOLLOW_LINKS)
                var complete = true
                children.forEach { if (!removeTree(it)) complete = false }
                if (!complete) return false
            }
            return remove(file) || !Files.exists(path, NOFOLLOW_LINKS)
        } catch (_: SecurityException) { return false }
    }

    fun clear(id: String): StorageResult {
        val roots = mutableListOf<File>()
        var complete = !Files.isSymbolicLink(sessions.toPath())
        if (complete) roots += workspace(id)
        // Prune matching folders before deletion; never mutate an active directory walk.
        if (!walk(media) { file, entry ->
            if (entry.isDirectory && file.name == id) { roots += file; false } else true
        }) complete = false
        roots.forEach { if (!removeTree(it)) complete = false }
        val remaining = measureSession(id)
        return remaining.copy(incomplete = remaining.incomplete || !complete)
    }
}

private fun storage(context: Context) = ChatFileStorage(
    File(context.filesDir, "senko-sessions"), File(context.filesDir, "media"),
    listOf("senko-runtime", "runtime-backups", "alpine-rootfs").map { File(context.filesDir, it) },
    context.getDatabasePath("senko.db"),
)

private fun formatStorageSize(context: Context, bytes: Long) = Formatter.formatFileSize(context, bytes)

@Composable
fun StorageManagementScreen(
    chatDao: ChatDao,
    onBack: () -> Unit,
    onRootfsClick: () -> Unit,
    onSessionClick: (sessionId: String) -> Unit = {},
) {
    val context = LocalContext.current
    val files = remember(context) { storage(context) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val state: StorageOverviewState = viewModel()
    var loading by remember { mutableStateOf(true) }

    LaunchedEffect(lifecycle, chatDao, files) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            loading = true
            try {
                state.overview = withContext(Dispatchers.IO) {
                    files.measure(chatDao.listSessions().map { it.id to it.title })
                }
            } catch (_: SecurityException) {
                state.overview = state.overview?.copy(incomplete = true)
            } finally {
                if (currentCoroutineContext().isActive) loading = false
            }
            awaitCancellation()
        }
    }

    SettingsPage(title = stringResource(R.string.storage_title), onBack = onBack) {
        val measured = state.overview
        SettingsGroup(header = stringResource(R.string.storage_section_overview)) {
            when {
                loading -> LoadingRow()
                measured == null -> IncompleteRow()
                else -> {
                    ValueRow(
                        icon = Icons.Outlined.Terminal,
                        title = stringResource(R.string.storage_overview_shell),
                        value = formatStorageSize(context, measured.environment),
                        onClick = onRootfsClick,
                    )
                    ValueRow(
                        icon = Icons.Outlined.Storage,
                        title = stringResource(R.string.storage_overview_database),
                        value = formatStorageSize(context, measured.database),
                    )
                    ValueRow(
                        icon = Icons.Outlined.ChatBubbleOutline,
                        title = stringResource(R.string.storage_overview_sessions),
                        value = formatStorageSize(context, measured.chats.sumOf { it.total }),
                    )
                    if (measured.incomplete) IncompleteRow()
                }
            }
        }
        SettingsGroup(header = stringResource(R.string.storage_section_sessions)) {
            when {
                loading -> LoadingRow()
                measured == null -> IncompleteRow()
                measured.chats.isEmpty() && measured.incomplete -> IncompleteRow()
                measured.chats.isEmpty() -> SenkoSectionEmpty(title = stringResource(R.string.storage_no_sessions))
                else -> measured.chats.forEach { chat ->
                    ValueRow(
                        modifier = Modifier.testTag("storage.chat.${chat.id}"),
                        title = chat.title ?: stringResource(R.string.storage_session_fallback_title),
                        userContent = true,
                        value = formatStorageSize(context, chat.total),
                        onClick = { onSessionClick(chat.id) },
                    )
                }
            }
        }
    }
}

@Composable
fun SessionStorageDetailScreen(
    sessionId: String,
    chatDao: ChatDao,
    onBack: () -> Unit,
    onBrowseFiles: (rootPath: String) -> Unit = {},
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val files = remember(context) { storage(context) }
    var session by remember(sessionId) { mutableStateOf<ChatSessionEntity?>(null) }
    var measured by remember(sessionId) { mutableStateOf<StorageResult?>(null) }
    var failure by remember(sessionId) { mutableStateOf(false) }
    var clearing by remember(sessionId) { mutableStateOf(false) }
    var confirmClear by remember(sessionId) { mutableStateOf(false) }

    LaunchedEffect(sessionId, files, chatDao) {
        try {
            val loaded = withContext(Dispatchers.IO) {
                chatDao.getSession(sessionId) to files.measureSession(sessionId)
            }
            session = loaded.first
            measured = loaded.second
        } catch (_: SecurityException) { failure = true }
    }
    val workspaceSize = measured?.files?.workspace ?: 0
    val mediaSize = measured?.files?.media ?: 0
    val total = measured?.files?.total ?: 0
    val hasFiles = measured != null && total > 0

    SettingsPage(
        title = session?.title ?: stringResource(R.string.storage_session_fallback_title),
        onBack = onBack,
    ) {
        SettingsGroup(header = stringResource(R.string.storage_section_senko_files)) {
            when {
                measured == null && !failure -> LoadingRow()
                measured == null -> IncompleteRow()
                workspaceSize > 0 -> ValueRow(
                    icon = Icons.Outlined.FolderOpen,
                    title = stringResource(R.string.storage_browse_files),
                    value = formatStorageSize(context, workspaceSize),
                    // These files are being deleted while clearing runs.
                    onClick = if (clearing) null else { { onBrowseFiles(files.workspace(sessionId).absolutePath) } },
                )
                measured?.incomplete == true -> IncompleteRow()
                else -> SenkoSectionEmpty(title = stringResource(R.string.storage_no_senko_files))
            }
        }
        SettingsGroup(header = stringResource(R.string.storage_section_media)) {
            when {
                measured == null && !failure -> LoadingRow()
                measured == null -> IncompleteRow()
                mediaSize > 0 -> ValueRow(
                    icon = Icons.Outlined.Image,
                    title = stringResource(R.string.storage_media_row),
                    value = formatStorageSize(context, mediaSize),
                )
                measured?.incomplete == true -> IncompleteRow()
                else -> SenkoSectionEmpty(title = stringResource(R.string.storage_no_media_files))
            }
        }
        SettingsGroup(footer = stringResource(R.string.storage_clear_session_footer)) {
            if (clearing) {
                SettingsItem(
                    title = stringResource(R.string.storage_clearing_status),
                    titleColor = MaterialTheme.colorScheme.error,
                    leading = { SenkoSpinner(size = SenkoControl.Spinner.small) },
                )
            } else {
                SettingsItem(
                    icon = Icons.Outlined.DeleteSweep,
                    iconTint = MaterialTheme.colorScheme.error,
                    title = stringResource(R.string.storage_clear_session_button),
                    titleColor = MaterialTheme.colorScheme.error,
                    enabled = hasFiles,
                    onClick = { confirmClear = true },
                    trailing = {
                        if (hasFiles) Text(
                            formatStorageSize(context, total),
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    },
                )
            }
            if (failure || measured?.incomplete == true) {
                IncompleteRow(Modifier.testTag("storage.cleanup.incomplete"))
            }
        }
    }

    if (confirmClear) {
        SenkoDialog(
            title = stringResource(R.string.storage_clear_confirm_title),
            text = stringResource(R.string.storage_clear_confirm_text),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { confirmClear = false }),
                SenkoDialogAction(stringResource(R.string.storage_clear_confirm_button), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    if (!clearing) {
                        confirmClear = false
                        clearing = true
                        scope.launch {
                            try {
                                measured = withContext(Dispatchers.IO) { files.clear(sessionId) }
                                failure = false
                            } catch (_: SecurityException) { failure = true }
                            finally { if (currentCoroutineContext().isActive) clearing = false }
                        }
                    }
                }),
            ),
            onDismiss = { confirmClear = false },
        )
    }
}

@Composable
private fun IncompleteRow(modifier: Modifier = Modifier) {
    SettingsItem(
        modifier = modifier,
        title = stringResource(R.string.storage_incomplete),
        titleColor = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

/** A row-height spinner while sizes are measured. */
@Composable
private fun LoadingRow() {
    Box(
        Modifier.fillMaxWidth().heightIn(min = SettingsMetrics.RowMinHeight),
        contentAlignment = Alignment.Center,
    ) {
        SenkoSpinner()
    }
}
