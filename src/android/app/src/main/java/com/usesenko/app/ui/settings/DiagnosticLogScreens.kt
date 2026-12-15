package com.usesenko.app.ui.settings

import com.usesenko.app.ui.components.SenkoIconButton
import android.content.Context
import android.content.ClipData
import android.content.Intent
import android.text.format.Formatter
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.DeleteSweep
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.usesenko.app.R
import com.usesenko.app.deeplink.DeepLinkCoordinator
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.chat.scaledSp
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SwitchRow
import com.usesenko.app.ui.settings.kit.ValueRow
import java.io.File
import java.io.FileNotFoundException
import java.io.Reader
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Check
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoSegmented
import com.usesenko.app.ui.theme.SenkoSpace

private const val TAB_LOGS = "logs"
private const val TAB_CONFIG_AUDIT = "config-audit"

internal fun diagnosticsTab(raw: String?): String = if (raw == TAB_CONFIG_AUDIT) TAB_CONFIG_AUDIT else TAB_LOGS

/** One owner listing, capped before metadata reads; the total covers the displayed snapshot. */
internal data class LogInventory(
    val daily: List<AppLogger.LogFileMeta>,
    val crashes: List<AppLogger.LogFileMeta>,
    /** Every file of the log folder, listed or not: what "Delete All Logs" removes. Null: not measured. */
    val folderBytes: Long? = null,
) {
    val totalBytes: Long get() = daily.sumOf { it.sizeBytes } + crashes.sumOf { it.sizeBytes }
    val isEmpty: Boolean get() = daily.isEmpty() && crashes.isEmpty()

    /** The figure beside "Delete All Logs": the whole folder it empties, or the listed files when not measured. */
    val storageBytes: Long get() = folderBytes ?: totalBytes

    /** Whether "Delete All Logs" has anything to remove, also files the lists leave out. */
    val hasFilesToDelete: Boolean get() = !isEmpty || storageBytes > 0

    companion object {
        fun fromFiles(files: List<File>, folderBytes: Long? = null): LogInventory {
            val ordered = files.filter { it.extension == "log" }.sortedByDescending { it.name }
            fun metadata(selected: List<File>) = selected.take(100).map {
                AppLogger.LogFileMeta(it.name, it.length(), it.lastModified())
            }
            return LogInventory(
                metadata(ordered.filter { it.name.startsWith("senko-") }),
                metadata(ordered.filter { it.name.startsWith("crash-") || it.name.startsWith("native-crash-") }),
                folderBytes,
            )
        }
        suspend fun load(): LogInventory = withContext(Dispatchers.IO) {
            fromFiles(AppLogger.listLogFiles(), AppLogger.totalSize())
        }
    }
}

/** Independently authored against the pinned native log-management contracts. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LogManagementScreen(
    onBack: () -> Unit,
    onLogFileClick: (fileName: String) -> Unit = {},
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val reverts: AuditRevertState = androidx.lifecycle.viewmodel.compose.viewModel()
    var tab by rememberSaveable { mutableStateOf(diagnosticsTab(DeepLinkCoordinator.consumePendingLogsTab())) }
    var enabled by remember { mutableStateOf(AppLogger.isEnabled(context)) }
    var inventory by remember { mutableStateOf(LogInventory(emptyList(), emptyList())) }
    var inventoryLoading by remember { mutableStateOf(true) }
    var confirmingDeletion by remember { mutableStateOf(false) }
    // Bumped when the page comes back to the front and when logging is switched on, so a new file is listed.
    var reloads by remember { mutableIntStateOf(0) }

    // The snapshot belongs to this screen, including while the history tab is open.
    LaunchedEffect(reloads) {
        inventory = LogInventory.load()
        inventoryLoading = false
    }
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        var resumedBefore = false
        val onResume = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                // The first resume is the page opening, which loads already.
                if (resumedBefore) reloads++
                resumedBefore = true
            }
        }
        lifecycleOwner.lifecycle.addObserver(onResume)
        onDispose { lifecycleOwner.lifecycle.removeObserver(onResume) }
    }

    SettingsPage(title = stringResource(R.string.log_title), onBack = onBack, scrollable = false) {
        Column(Modifier.fillMaxSize()) {
            SenkoSegmented(
                options = listOf(TAB_LOGS to stringResource(R.string.log_title), TAB_CONFIG_AUDIT to stringResource(R.string.logs_tab_config_changes)),
                selection = tab,
                onSelect = { tab = it },
                modifier = Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s8),
            )
            if (tab == TAB_CONFIG_AUDIT) {
                ConfigAuditScreen(reverts, Modifier.fillMaxSize())
            } else {
                Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
                    SettingsGroup(
                        header = stringResource(R.string.log_section_logging),
                        footer = stringResource(R.string.log_section_logging_footer),
                    ) {
                        SwitchRow(stringResource(R.string.log_enable_switch), enabled, {
                            enabled = it
                            AppLogger.setEnabled(context, it)
                            if (it) reloads++
                        })
                    }
                    if (inventoryLoading) {
                        Box(Modifier.fillMaxWidth().padding(vertical = 32.dp), contentAlignment = Alignment.Center) {
                            SenkoSpinner()
                        }
                    } else {
                        SettingsGroup(
                            header = stringResource(R.string.log_section_files),
                            footer = stringResource(R.string.log_section_files_footer),
                        ) {
                            if (inventory.daily.isEmpty()) {
                                SettingsItem(
                                    title = stringResource(R.string.log_no_files),
                                    icon = Icons.Outlined.Description,
                                    titleColor = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            } else {
                                inventory.daily.forEach { file ->
                                    ValueRow(title = file.name, value = Formatter.formatShortFileSize(context, file.sizeBytes), userContent = true,
                                        icon = Icons.Outlined.Description, onClick = { onLogFileClick(file.name) })
                                }
                            }
                        }
                        if (inventory.crashes.isNotEmpty()) {
                            SettingsGroup(
                                header = stringResource(R.string.logs_crash_logs_header),
                                footer = pluralStringResource(R.plurals.logs_crash_logs_footer, inventory.crashes.size, inventory.crashes.size),
                            ) {
                                inventory.crashes.forEach { file ->
                                    ValueRow(title = file.name, value = Formatter.formatShortFileSize(context, file.sizeBytes), userContent = true,
                                        icon = Icons.Outlined.ErrorOutline, onClick = { onLogFileClick(file.name) })
                                }
                            }
                        }
                        if (inventory.hasFilesToDelete) {
                            val size = Formatter.formatShortFileSize(context, inventory.storageBytes)
                            SettingsGroup(
                                header = stringResource(R.string.log_section_storage),
                                footer = stringResource(R.string.log_section_storage_footer, size),
                            ) {
                                SettingsItem(
                                    title = stringResource(R.string.log_delete_all_title),
                                    icon = Icons.Outlined.DeleteSweep,
                                    iconTint = MaterialTheme.colorScheme.error,
                                    titleColor = MaterialTheme.colorScheme.error,
                                    onClick = { confirmingDeletion = true },
                                    trailing = { Text(size, style = MaterialTheme.typography.bodyMedium,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant) },
                                )
                            }
                        }
                    }
                    Spacer(Modifier.height(24.dp))
                }
            }
        }
    }
    if (confirmingDeletion) {
        SenkoDialog(
            title = stringResource(R.string.log_delete_confirm_title),
            text = stringResource(R.string.log_delete_confirm_text),
            actions = listOf(
                SenkoDialogAction(stringResource(android.R.string.cancel), Icons.Outlined.Close, onClick = { confirmingDeletion = false }),
                SenkoDialogAction(stringResource(R.string.log_delete_confirm), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    confirmingDeletion = false
                    scope.launch {
                        withContext(Dispatchers.IO) { AppLogger.clearLogs() }
                        inventory = LogInventory.load()
                    }
                }),
            ),
            onDismiss = { confirmingDeletion = false },
        )
    }
}

@Composable
internal fun LogDetailScreen(
    fileName: String,
    onBack: () -> Unit,
    openLog: suspend (File) -> IndexedLogText = { IndexedLogText.open(it) },
) {
    val context = LocalContext.current
    val file = remember(context, fileName) { File(File(context.filesDir, "logs"), fileName) }
    val scroll = rememberLazyListState()
    val shareScope = rememberCoroutineScope()
    var loading by remember(fileName) { mutableStateOf(true) }
    var error by remember(fileName) { mutableStateOf<String?>(null) }
    var lineCount by remember(fileName) { mutableIntStateOf(0) }
    var visibleText by remember(fileName) { mutableStateOf<Map<Int, String>>(emptyMap()) }
    // Plain remembered: a recreation closes the question and shares nothing.
    var confirmingShare by remember(fileName) { mutableStateOf(false) }

    LaunchedEffect(fileName) {
        var owner: IndexedLogText? = null
        try {
            withContext(Dispatchers.IO) {
                // Assign inside the IO context so a cancelled return still has an owner.
                owner = openLog(file)
                coroutineContext.ensureActive()
            }
            val reader = checkNotNull(owner)
            lineCount = reader.lineCount
            snapshotFlow {
                val firstPage = scroll.firstVisibleItemIndex / IndexedLogText.PAGE_ROWS
                val lastRow = scroll.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: scroll.firstVisibleItemIndex
                firstPage to maxOf(firstPage, lastRow / IndexedLogText.PAGE_ROWS)
            }
                .distinctUntilChanged()
                .collectLatest { (firstPage, lastPage) ->
                    val pages = withContext(Dispatchers.IO) {
                        buildMap {
                            val first = (firstPage - 1).coerceAtLeast(0)
                            for (page in first..lastPage + 1) {
                                val start = page * IndexedLogText.PAGE_ROWS
                                if (start >= reader.lineCount) break
                                reader.page(start).forEachIndexed { index, text -> put(start + index, text) }
                            }
                        }
                    }
                    visibleText = pages
                    loading = false
                }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: Exception) {
            error = if (failure is FileNotFoundException) context.getString(R.string.log_not_found)
                else context.getString(R.string.log_error_reading, failure.message.orEmpty())
            loading = false
            // The reader remains owned by the displayed detail until it leaves composition.
            awaitCancellation()
        } finally {
            withContext(NonCancellable + Dispatchers.IO) { owner?.close() }
        }
    }

    SettingsPage(
        title = fileName,
        onBack = onBack,
        scrollable = false,
        actions = {
            SenkoIconButton(Icons.Outlined.Share, stringResource(R.string.common_share), onClick = { confirmingShare = true }, selected = null)
        },
    ) {
        Box(Modifier.fillMaxSize()) {
            when {
                loading -> SenkoSpinner(modifier = Modifier.align(Alignment.Center))
                error != null -> SenkoSectionEmpty(title = error.orEmpty(), icon = Icons.Outlined.ErrorOutline)
                else -> LazyColumn(Modifier.fillMaxSize().padding(12.dp), state = scroll) {
                    items(lineCount, key = { it }) { index ->
                        Text(
                            visibleText[index].orEmpty(),
                            modifier = Modifier.fillMaxWidth().heightIn(min = 20.dp),
                            style = MaterialTheme.typography.bodySmall,
                            fontFamily = FontFamily.Monospace,
                            fontSize = scaledSp(12f),
                            lineHeight = scaledSp(17f),
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                    }
                }
            }
        }
    }
    if (confirmingShare) {
        // Nothing leaves the app, and no copy is staged, before the user has read what such a file can hold.
        SenkoDialog(
            title = stringResource(R.string.log_share_confirm_title),
            text = stringResource(R.string.log_share_confirm_text),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { confirmingShare = false }),
                SenkoDialogAction(stringResource(R.string.common_share), Icons.Outlined.Check, SenkoActionKind.Primary, onClick = {
                    confirmingShare = false
                    shareScope.launch(Dispatchers.IO) { shareLogFile(context, file) }
                }),
            ),
            onDismiss = { confirmingShare = false },
        )
    }
}

/**
 * Hands [file] to the system's share sheet as a copy staged in the swept share folder ([SharedSecretFiles]); when
 * that fails, its first 100,000 characters as text. The log page calls it only after its question was confirmed, so
 * the confirmation covers both ways.
 */
internal fun shareLogFile(
    context: Context,
    file: File,
    uriProvider: (Context, File) -> android.net.Uri = { source, path ->
        FileProvider.getUriForFile(source, "${source.packageName}.fileprovider", path)
    },
) {
    if (!file.isFile) return
    val title = context.getString(R.string.log_share_chooser)
    var staged: File? = null
    try {
        // Another app reads a copy from the swept share folder, never the log folder itself.
        staged = SharedSecretFiles.stageCopy(context.cacheDir, SharedSecretFiles.Kind.Log, file)
            ?: throw java.io.IOException("the log could not be copied for sharing")
        val uri = uriProvider(context, staged)
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_STREAM, uri)
            clipData = ClipData.newRawUri(staged.name, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        context.startActivity(Intent.createChooser(send, title).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
    } catch (failure: Exception) {
        // The copy was not handed over: it does not wait for the next sweep.
        staged?.delete()
        AppLogger.warning("LogShare", "FileProvider share failed for ${file.name}: ${failure.javaClass.simpleName}: ${com.usesenko.app.util.SecretRedaction.errorAnswer(failure.message.orEmpty(), 120)} — falling back to EXTRA_TEXT")
        val text = runCatching { file.reader().use(::readLogShareText) }.getOrNull() ?: return
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, text)
        }
        context.startActivity(Intent.createChooser(send, title))
    }
}

/** Matches the existing UTF-16 share cap without allocating the complete file. */
internal fun readLogShareText(reader: Reader): String {
    val characters = CharArray(100_000)
    var count = 0
    while (count < characters.size) {
        val read = reader.read(characters, count, characters.size - count)
        if (read < 0) break
        count += read
    }
    return String(characters, 0, count)
}
