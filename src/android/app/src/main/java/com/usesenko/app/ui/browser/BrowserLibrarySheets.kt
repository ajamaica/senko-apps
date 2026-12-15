package com.usesenko.app.ui.browser

import android.content.Context
import android.content.Intent
import android.text.format.Formatter
import android.webkit.MimeTypeMap
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.usesenko.app.R
import com.usesenko.app.browser.BrowserHistoryStore
import com.usesenko.app.browser.BrowserTabPool
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoProgressBar
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.theme.LocalSenkoPalette
import com.usesenko.app.ui.theme.SenkoType
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import com.usesenko.app.ui.theme.SenkoIconSize

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BrowserHistorySheet(historyStore: BrowserHistoryStore, onNavigate: (String) -> Unit, onDismiss: () -> Unit) {
    var query by remember { mutableStateOf("") }
    var revision by remember { mutableIntStateOf(0) }
    var confirming by remember { mutableStateOf(false) }
    val groups = remember(historyStore, query, revision) {
        if (query.isBlank()) historyStore.groupedByDay()
        else linkedMapOf("Results" to historyStore.search(query))
    }
    ModalBottomSheet(onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        contentColor = MaterialTheme.colorScheme.onSurfaceVariant) {
        Column(Modifier.fillMaxWidth().fillMaxHeight(0.8f).navigationBarsPadding().padding(top = 8.dp)) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                LibraryTitle(R.string.browser_history_title, Modifier.weight(1f))
                // Secondary, as heavy as Done: the old text button carried no red; the confirmation's own action is destructive.
                SenkoActionButton(stringResource(R.string.browser_history_clear), Icons.Default.Delete, { confirming = true },
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                Spacer(Modifier.width(8.dp))
                SenkoActionButton(stringResource(R.string.browser_history_done), Icons.Default.Check, onDismiss,
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
            }
            Spacer(Modifier.height(12.dp))
            SenkoSearchField(query, { query = it }, stringResource(R.string.browser_history_search),
                Modifier.padding(horizontal = 16.dp))
            Spacer(Modifier.height(12.dp))
            if (groups.values.all { it.isEmpty() }) {
                Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) {
                    SenkoSectionEmpty(title = stringResource(R.string.browser_history_empty_title),
                        message = stringResource(R.string.browser_history_empty_subtitle))
                }
            } else {
                LazyColumn(Modifier.fillMaxWidth().weight(1f)) {
                    groups.forEach { (day, entries) ->
                        if (entries.isNotEmpty()) {
                            item(key = "day:$day") {
                                val heading = when (day) {
                                    "Today" -> stringResource(R.string.time_today)
                                    "Yesterday" -> stringResource(R.string.time_yesterday)
                                    "Results" -> stringResource(R.string.browser_history_results)
                                    else -> day
                                }
                                Text(heading, Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 4.dp),
                                    style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.SemiBold)
                            }
                            items(entries, key = { "entry:${it.id}" }) { entry ->
                                HistoryEntry(entry) { onNavigate(entry.url) }
                                HorizontalDivider(Modifier.padding(start = 46.dp))
                            }
                        }
                    }
                }
            }
        }
    }
    if (confirming) SenkoDialog(
        title = stringResource(R.string.browser_history_clear_dialog_title),
        text = stringResource(R.string.browser_history_clear_dialog_message),
        actions = listOf(
            SenkoDialogAction(stringResource(R.string.cancel), Icons.Default.Close) { confirming = false },
            SenkoDialogAction(stringResource(R.string.browser_history_clear), Icons.Default.Delete, SenkoActionKind.Destructive) {
                historyStore.clear(); revision++; confirming = false
            },
        ),
        onDismiss = { confirming = false },
    )
}

@Composable
private fun LibraryTitle(resource: Int, modifier: Modifier = Modifier) {
    Text(stringResource(resource), modifier, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
}

@Composable
private fun HistoryEntry(entry: BrowserHistoryStore.Entry, navigate: () -> Unit) {
    val clock = remember { SimpleDateFormat("HH:mm", Locale.getDefault()) }
    Row(Modifier.fillMaxWidth().clickable(onClick = navigate).padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(Icons.Default.Language, contentDescription = null, modifier = Modifier.size(SenkoIconSize.control),
            tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f))
        Column(Modifier.weight(1f)) {
            Text(entry.title.ifBlank { entry.domain }, style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(entry.url, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis,
                color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f))
        }
        Text(clock.format(Date(entry.timestamp)), style = SenkoType.micro,
            color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f))
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BrowserDownloadsSheet(tabPool: BrowserTabPool, onDismiss: () -> Unit) {
    val entries by tabPool.downloads.collectAsState()
    val context = LocalContext.current
    // Mark the entries present when this panel opens. Repeating this on progress
    // updates can race the retained pool's download-worker state publication.
    LaunchedEffect(tabPool) { tabPool.markDownloadsSeen() }
    ModalBottomSheet(onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        contentColor = MaterialTheme.colorScheme.onSurfaceVariant) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                LibraryTitle(R.string.browser_downloads_title, Modifier.weight(1f))
                if (entries.any { it.state != BrowserTabPool.DownloadState.DOWNLOADING }) {
                    SenkoActionButton(stringResource(R.string.browser_downloads_clear), Icons.Default.ClearAll, tabPool::clearFinishedDownloads,
                        kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                }
            }
            if (entries.isEmpty()) {
                SenkoSectionEmpty(title = stringResource(R.string.browser_downloads_empty), modifier = Modifier.fillMaxWidth())
            } else {
                LazyColumn(Modifier.fillMaxWidth().weight(1f, fill = false)) {
                    items(entries, key = { it.id }) { entry ->
                        DownloadItem(entry, { tabPool.cancelDownload(entry.id) }, { openDownloadedFile(context, entry) })
                        HorizontalDivider()
                    }
                }
            }
            Spacer(Modifier.height(24.dp))
        }
    }
}

@Composable
private fun DownloadItem(entry: BrowserTabPool.DownloadEntry, cancel: () -> Unit, open: () -> Unit) {
    val context = LocalContext.current
    val active = entry.state == BrowserTabPool.DownloadState.DOWNLOADING
    val failed = entry.state == BrowserTabPool.DownloadState.FAILED
    val icon = when (entry.state) {
        BrowserTabPool.DownloadState.DOWNLOADING -> Icons.Default.Download
        BrowserTabPool.DownloadState.COMPLETED -> Icons.Default.CheckCircle
        BrowserTabPool.DownloadState.FAILED -> Icons.Default.ErrorOutline
    }
    val tint = when (entry.state) {
        BrowserTabPool.DownloadState.DOWNLOADING -> MaterialTheme.colorScheme.primary
        BrowserTabPool.DownloadState.COMPLETED -> LocalSenkoPalette.current.success
        BrowserTabPool.DownloadState.FAILED -> MaterialTheme.colorScheme.error
    }
    val fraction = if (entry.totalBytes > 0) (entry.bytesDone.toDouble() / entry.totalBytes).toFloat().coerceIn(0f, 1f) else null
    val done = Formatter.formatShortFileSize(context, entry.bytesDone)
    val detail = when {
        failed -> entry.failureReason ?: stringResource(R.string.browser_downloads_failed)
        active && fraction != null -> "${(fraction * 100).toInt()}% · $done / ${Formatter.formatShortFileSize(context, entry.totalBytes)}"
        else -> done
    }
    Row(Modifier.fillMaxWidth().padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(SenkoIconSize.large))
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(BrowserTabPool.middleTruncated(entry.filename, head = 24, tail = 12), style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Spacer(Modifier.height(2.dp))
            Text(detail, style = MaterialTheme.typography.labelSmall,
                color = if (failed) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
            if (active) {
                Spacer(Modifier.height(4.dp))
                if (fraction == null) SenkoProgressBar()
                else SenkoProgressBar(progress = { fraction })
            }
        }
        if (!failed) Spacer(Modifier.width(8.dp))
        when (entry.state) {
            BrowserTabPool.DownloadState.DOWNLOADING ->
                SenkoIconButton(Icons.Default.Cancel, stringResource(R.string.browser_downloads_cancel), cancel, selected = null)
            BrowserTabPool.DownloadState.COMPLETED ->
                SenkoIconButton(Icons.AutoMirrored.Filled.OpenInNew, stringResource(R.string.browser_downloads_open), open, selected = null)
            BrowserTabPool.DownloadState.FAILED -> Unit
        }
    }
}

private fun openDownloadedFile(context: Context, entry: BrowserTabPool.DownloadEntry) {
    val file = entry.destination?.takeIf { it.exists() } ?: return
    runCatching {
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
        val view = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase(Locale.ROOT)) ?: "*/*")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        context.startActivity(Intent.createChooser(view, null))
    }.onFailure { error ->
        AppLogger.warning("Browser", "Unable to open downloaded file: ${error.message}")
    }
}
