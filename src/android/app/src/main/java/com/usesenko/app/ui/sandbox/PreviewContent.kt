package com.usesenko.app.ui.sandbox

import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Apps
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import android.app.Application
import android.content.Intent
import android.webkit.WebView
import androidx.compose.foundation.Image
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.InsertDriveFile
import androidx.compose.material.icons.filled.Android
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import com.usesenko.app.ui.theme.SenkoType
import androidx.compose.ui.viewinterop.AndroidView
import com.usesenko.app.R
import com.usesenko.app.ui.chat.MarkdownDocument
import com.usesenko.app.ui.media.InlineAudioPlayer
import com.usesenko.app.ui.media.InlineVideoPlayer
import com.usesenko.app.ui.preview.LocalHtmlPage
import kotlinx.coroutines.*
import java.nio.file.Files
import com.usesenko.app.ui.direction.KeepLtr
import com.usesenko.app.ui.direction.withContentDirection
import com.usesenko.app.ui.theme.SenkoIconSize

@Composable
internal fun PreviewContent(item: FileItem, kind: PreviewKind, open: () -> Unit, app: PreviewApp? = null, openInApp: (() -> Unit)? = null,
    notes: com.usesenko.app.ui.components.SenkoPassingNoteState? = null) {
    when (kind) {
        PreviewKind.TEXT, PreviewKind.JSON, PreviewKind.MARKDOWN, PreviewKind.TABLE ->
            PreviewLoaded(item, {
                val raw = PreviewDocument.text(item.file)
                val text = if (kind == PreviewKind.JSON) PreviewDocument.json(raw) else raw
                val table = if (kind == PreviewKind.TABLE) PreviewDocument.table(raw, if (item.file.extension.equals("tsv", true)) '\t' else ',') else null
                text to table
            }) { (source, table) ->
                Column(Modifier.fillMaxSize()) {
                    if (source.truncated) Text(stringResource(R.string.filepreview_truncated_kb, PreviewDocument.TEXT_LIMIT / 1000, item.formattedSize),
                        Modifier.padding(12.dp).testTag("preview.truncated"), style = MaterialTheme.typography.labelSmall)
                    when (kind) {
                        PreviewKind.MARKDOWN -> MarkdownDocument(source.value, Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), notes = notes)
                        PreviewKind.TABLE -> PreviewTableView(requireNotNull(table), item)
                        else -> {
                            val text = source.value
                            // Source and JSON keep their left-to-right layout and scroll; a prose line still reads in
                            // its own direction.
                            KeepLtr {
                                Box(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).horizontalScroll(rememberScrollState())) {
                                    Text(text, Modifier.padding(12.dp).testTag("preview.text"), softWrap = false,
                                        style = SenkoType.caption.copy(fontFamily = FontFamily.Monospace, lineHeight = 1.5.em)
                                            .withContentDirection())
                                }
                            }
                        }
                    }
                }
            }
        PreviewKind.ARCHIVE -> PreviewLoaded(item, { PreviewDocument.archive(item.file) }) { entries ->
            Column {
                Text(pluralStringResource(R.plurals.filepreview_archive_entries, entries.size, entries.size, item.formattedSize), Modifier.padding(12.dp))
                LazyColumn(Modifier.fillMaxSize().testTag("preview.archive")) {
                    items(entries.size) { index ->
                        val entry = entries[index]
                        ListItem(headlineContent = { Text(entry.name, fontFamily = FontFamily.Monospace) },
                            supportingContent = if (entry.directory) null else ({ Text(android.text.format.Formatter.formatFileSize(LocalContext.current, entry.bytes)) }))
                    }
                }
            }
        }
        PreviewKind.HTML -> {
            // An address the page tried to leave for waits on the same prompt as every other preview.
            var leaving by remember(item.file) { mutableStateOf<String?>(null) }
            // A refused link or a failed hand-off says so over the page: the screen's notes, or the page's own.
            val pageNotes = notes ?: remember(item.file) { com.usesenko.app.ui.components.SenkoPassingNoteState() }
            Box(Modifier.fillMaxSize()) {
                AndroidView(factory = { WebView(it).also { view -> LocalHtmlPage.load(view, item.file, ask = { url -> leaving = url }, notes = pageNotes) } },
                    modifier = Modifier.fillMaxSize().testTag("preview.html"), onRelease = { it.destroy() })
                leaving?.let { url ->
                    com.usesenko.app.ui.preview.OpenInBrowserPrompt(url, { leaving }, { leaving = null }, null, pageNotes, Modifier.align(Alignment.TopCenter))
                }
                if (notes == null) com.usesenko.app.ui.components.SenkoPassingNoteHost(pageNotes,
                    Modifier.align(Alignment.BottomCenter).padding(bottom = com.usesenko.app.ui.theme.SenkoSpace.s24))
            }
        }
        PreviewKind.AUDIO, PreviewKind.VIDEO -> Column(Modifier.padding(16.dp)) {
            if (kind == PreviewKind.AUDIO) InlineAudioPlayer(filePath = item.file.absolutePath)
            else InlineVideoPlayer(filePath = item.file.absolutePath)
            Text(item.formattedSize, Modifier.padding(top = 12.dp), style = MaterialTheme.typography.bodySmall)
        }
        PreviewKind.PDF -> PreviewPdfView(item, open)
        PreviewKind.PACKAGE -> PreviewPackageView(item)
        PreviewKind.OFFICE -> PreviewFallback(item, stringResource(R.string.filepreview_office_subtitle), open, app, openInApp)
        PreviewKind.INFO -> PreviewFallback(item, stringResource(R.string.filepreview_not_available))
        PreviewKind.PROJECT -> PreviewProject(item)
        PreviewKind.GALLERY -> Unit // The gallery owns its own window and actions.
    }
}

@Composable
internal fun PreviewMessage(message: String, error: Boolean = false) {
    Box(Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
        Text(message, Modifier.testTag(if (error) "preview.error" else "preview.loading"),
            color = if (error) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
internal fun <T> PreviewLoaded(key: Any, load: suspend () -> T, errorContent: (@Composable (Throwable) -> Unit)? = null, content: @Composable (T) -> Unit) {
    val result by produceState<Result<T>?>(null, key) {
        value = try { Result.success(withContext(Dispatchers.IO) { load() }) }
        catch (cancel: CancellationException) { throw cancel }
        catch (error: Exception) { Result.failure(error) }
    }
    val loaded = result
    when {
        loaded == null -> PreviewMessage(stringResource(R.string.filepreview_loading))
        loaded.isFailure -> if (errorContent != null) errorContent(loaded.exceptionOrNull()!!)
            else PreviewMessage(loaded.exceptionOrNull()?.localizedMessage ?: stringResource(R.string.filepreview_file_read_error), true)
        else -> content(loaded.getOrThrow())
    }
}

@Composable
private fun PreviewTableView(table: PreviewTable, item: FileItem) = KeepLtr {
    // CSV/TSV columns run left-to-right like a sheet.
    Column(Modifier.fillMaxSize()) {
        if (table.moreRows) Text(pluralStringResource(R.plurals.filepreview_truncated_rows, 200, 200, item.formattedSize),
            Modifier.padding(12.dp).testTag("preview.rows.truncated"), style = MaterialTheme.typography.labelSmall)
        LazyColumn(Modifier.fillMaxSize().horizontalScroll(rememberScrollState()).testTag("preview.table")) {
            items(table.rows.size) { index ->
                Row(Modifier.padding(12.dp, 6.dp)) {
                    table.rows[index].forEach { cell -> Text(cell, Modifier.width(156.dp).padding(end = 16.dp), maxLines = 1,
                        style = SenkoType.caption.copy(fontFamily = FontFamily.Monospace), fontWeight = if (index == 0) FontWeight.Bold else FontWeight.Normal) }
                }
                if (index == 0) HorizontalDivider()
            }
        }
    }
}

@Composable
internal fun PreviewFallback(item: FileItem, message: String, open: (() -> Unit)? = null, app: PreviewApp? = null, openInApp: (() -> Unit)? = null) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).testTag("preview.info")) {
        Column(Modifier.fillMaxWidth().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Icon(Icons.AutoMirrored.Filled.InsertDriveFile, null, Modifier.size(SenkoIconSize.hero))
            Text(message)
            if (app != null && openInApp != null) SenkoActionButton(stringResource(R.string.filepreview_open_in_app, stringResource(app.label)),
                Icons.AutoMirrored.Outlined.OpenInNew, openInApp, modifier = Modifier.testTag("preview.openInApp.primary"))
            if (open != null) SenkoActionButton(stringResource(R.string.filepreview_open_externally), Icons.Outlined.Apps, open,
                kind = SenkoActionKind.Secondary, modifier = Modifier.testTag("preview.open"))
        }
        PreviewMetadata(item)
    }
}

@Composable
private fun PreviewMetadata(item: FileItem) {
    val attributes = buildList {
        add(R.string.filebrowser_sort_name to item.name)
        add(R.string.filebrowser_sort_size to item.formattedSize)
        if (item.file.extension.isNotEmpty()) add(R.string.filepreview_attr_type to item.file.extension.uppercase())
        val modified = item.modifiedMs.takeIf { it > 0 } ?: item.file.lastModified()
        if (modified > 0) add(R.string.office_info_modified to FileBrowserViewModel.formatDate(modified))
        add(R.string.rootfs_path_label to (item.guestPath ?: item.file.absolutePath))
        if (item.isSymlink) runCatching { Files.readSymbolicLink(item.file.toPath()).toString() }.getOrNull()?.let {
            add(R.string.filepreview_attr_link_target to it)
        }
    }
    HorizontalDivider()
    attributes.forEach { (label, value) -> ListItem(headlineContent = { Text(value) }, overlineContent = { Text(stringResource(label)) }) }
}

@Composable
private fun PreviewPackageView(item: FileItem) {
    val context = LocalContext.current
    PreviewLoaded(item, { inspectPreviewPackage(context, item.file) }) { info ->
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).testTag("preview.package")) {
            Column(Modifier.fillMaxWidth().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                // style: exception (Document and canvas content: the placeholder app icon in a package preview, at the real icon's 72)
                if (info?.icon == null) Icon(Icons.Default.Android, null, Modifier.size(72.dp))
                else Image(info.icon.asImageBitmap(), null, Modifier.size(72.dp))
                Text(info?.label ?: item.name, style = MaterialTheme.typography.titleMedium)
                info?.id?.let { Text(it) }; info?.version?.let { Text(it) }
                Text(item.formattedSize)
                if (info == null) Text(stringResource(R.string.filepreview_apk_unreadable))
            }
            PreviewMetadata(item)
        }
    }
}

@Composable
private fun PreviewProject(item: FileItem) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }
    Column(Modifier.fillMaxSize().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically)) {
        Text("Editable image project", style = MaterialTheme.typography.titleMedium)
        Text("Open in Images to edit layers, masks, and text.")
        failure?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        SenkoActionButton(if (busy) "Opening…" else "Open in Images", Icons.Outlined.Image, enabled = !busy, kind = SenkoActionKind.Secondary, onClick = {
            busy = true; failure = null
            scope.launch {
                try {
                    val model = com.usesenko.app.images.ImagesModel.get(context.applicationContext as Application)
                    withContext(Dispatchers.IO) { model.openProjectFile(item.file).get() }
                    context.startActivity(Intent(context, com.usesenko.app.images.ui.ImagesActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT))
                } catch (cancel: CancellationException) { throw cancel }
                catch (error: Exception) { failure = (error.cause?.localizedMessage ?: error.localizedMessage).orEmpty().take(240) }
                finally { busy = false }
            }
        })
    }
}
