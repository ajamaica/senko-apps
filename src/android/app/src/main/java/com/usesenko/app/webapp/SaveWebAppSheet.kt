package com.usesenko.app.webapp

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import androidx.compose.material.icons.automirrored.outlined.AddToHomeScreen
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ErrorOutline
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID

sealed class WebAppSource {
    abstract val fileName: String
    data class ChatAttachment(val uri: Uri, override val fileName: String, val sessionId: String, val sessionTitle: String?) : WebAppSource()
    data class HostFile(val file: File, override val fileName: String, val pathScope: String, val scopeContext: String?, val linuxPath: String) : WebAppSource()
}

private enum class IconPreset(val imageVector: ImageVector) {
    Globe(Icons.Filled.Public), Chart(Icons.Filled.Insights), Book(Icons.Filled.Book),
    App(Icons.Filled.Apps), Video(Icons.Filled.VideoLibrary), Game(Icons.Filled.SportsEsports),
    Music(Icons.Filled.MusicNote), Generic(Icons.Filled.AppShortcut)
}
private sealed interface IconChoice {
    data class Preset(val preset: IconPreset) : IconChoice
    data class Webpage(val path: String) : IconChoice
    data class Gallery(val uri: Uri) : IconChoice
}
private data class PreparedApp(val file: File, val path: String, val scope: String, val context: String?, val session: String?)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AddToHomeSheet(source: WebAppSource, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val jobs = rememberCoroutineScope()
    var title by remember(source) { mutableStateOf(source.fileName.substringBeforeLast('.')) }
    var titleEdited by remember(source) { mutableStateOf(false) }
    var selection by remember(source) { mutableStateOf<IconChoice>(IconChoice.Preset(IconPreset.Globe)) }
    var iconEdited by remember(source) { mutableStateOf(false) }
    var prepared by remember(source) { mutableStateOf<PreparedApp?>(null) }
    var webpageIcon by remember(source) { mutableStateOf<String?>(null) }
    var saving by remember(source) { mutableStateOf(false) }
    // In-sheet failures; a result that closes the sheet stays a system toast (it outlives the sheet).
    val notes = rememberSenkoPassingNoteState()
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) { selection = IconChoice.Gallery(uri); iconEdited = true }
    }
    LaunchedEffect(source) {
        try {
            val result = withContext(Dispatchers.IO) {
                val app = when (source) {
                    is WebAppSource.HostFile -> {
                        require(source.file.isFile) { "The shortcut source must be a file" }
                        PreparedApp(source.file, source.linuxPath, source.pathScope, source.scopeContext, null)
                    }
                    is WebAppSource.ChatAttachment -> {
                        val relative = UUID.randomUUID().toString() + "/" + File(source.fileName).name.ifBlank { "app.html" }
                        val file = File(context.filesDir, "sessions/${source.sessionId}/attachments/$relative")
                        file.parentFile?.mkdirs()
                        try {
                            requireNotNull(context.contentResolver.openInputStream(source.uri)).use { input -> file.outputStream().use { input.copyTo(it) } }
                        } catch (error: Exception) { file.parentFile?.deleteRecursively(); throw error }
                        PreparedApp(file, relative, "session_attachment", source.sessionId, source.sessionId)
                    }
                }
                Triple(app, parseHtmlTitle(app.file), WebAppIconExtractor.extractFromHtml(app.file.path)?.localPath)
            }
            prepared = result.first
            if (!titleEdited && title.isEmpty()) title = result.second ?: source.fileName.substringBeforeLast('.')
            webpageIcon = result.third
            if (!iconEdited) result.third?.let { selection = IconChoice.Webpage(it) }
        } catch (cancelled: CancellationException) { throw cancelled }
        catch (_: Exception) { notes.show(context.getString(R.string.webapp_pin_failed), Icons.Outlined.ErrorOutline) }
    }
    fun save() {
        val input = prepared ?: return
        if (saving || title.isBlank()) return
        saving = true
        val savedTitle = title.trim()
        val icon = selection
        jobs.launch {
            var bitmap: Bitmap? = null
            try {
                val record = withContext(Dispatchers.IO) {
                    require(input.file.isFile) { "The shortcut source is no longer available" }
                    bitmap = renderIconBitmap(context, icon, savedTitle)
                    val reference = when (icon) {
                        is IconChoice.Preset -> "preset:" + icon.preset.name.lowercase(java.util.Locale.ROOT)
                        is IconChoice.Webpage -> "html"
                        is IconChoice.Gallery -> "file:" + icon.uri.toString()
                    }
                    (context.applicationContext as SenkoApp).webAppShortcutRepository.create(
                        htmlPath = input.path, pathScope = input.scope, scopeContext = input.context,
                        title = savedTitle, iconRef = reference, iconCachePath = null, sourceSessionId = input.session)
                }
                val accepted = ShortcutPinner.pin(context, record, bitmap)
                // style: exception (System alerts, menus and lists: the sheet closes right after, so the result outlives it as a system toast)
                Toast.makeText(context, if (accepted) R.string.webapp_pin_success else R.string.webapp_pin_failed, Toast.LENGTH_SHORT).show()
                onDismiss()
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { notes.show(context.getString(R.string.webapp_pin_failed), Icons.Outlined.ErrorOutline) }
            finally { bitmap?.recycle(); saving = false }
        }
    }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
      Box {
        Column(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s20).padding(top = SenkoSpace.s8, bottom = SenkoSpace.s32)) {
            Text(stringResource(R.string.webapp_add_to_home), style = SenkoType.title)
            Spacer(Modifier.height(SenkoSpace.s16))
            SenkoField(stringResource(R.string.webapp_sheet_title_label), title, { title = it; titleEdited = true })
            Spacer(Modifier.height(SenkoSpace.s16))
            Text(stringResource(R.string.webapp_sheet_session_label), style = MaterialTheme.typography.labelLarge)
            Spacer(Modifier.height(6.dp))
            Text(when(source) {
                is WebAppSource.ChatAttachment -> source.sessionTitle ?: source.sessionId
                is WebAppSource.HostFile -> source.linuxPath
            }, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.height(16.dp))
            Text(stringResource(R.string.webapp_sheet_icon_label), style = MaterialTheme.typography.labelLarge)
            Spacer(Modifier.height(8.dp))
            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                webpageIcon?.let { path ->
                    item {
                        IconOption(selection is IconChoice.Webpage, { selection = IconChoice.Webpage(path); iconEdited = true }) {
                            IconImage(IconChoice.Webpage(path)) { Icon(Icons.Filled.Web, null, Modifier.size(SenkoIconSize.large)) }
                        }
                    }
                }
                items(IconPreset.entries) { preset ->
                    IconOption(selection == IconChoice.Preset(preset), { selection = IconChoice.Preset(preset); iconEdited = true }) {
                        Icon(preset.imageVector, null, Modifier.size(SenkoIconSize.large))
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                IconOption(selection is IconChoice.Gallery, { picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }) {
                    val gallery = selection as? IconChoice.Gallery
                    if (gallery == null) Icon(Icons.Filled.PhotoLibrary, null, Modifier.size(SenkoIconSize.large))
                    else IconImage(gallery) { Icon(Icons.Filled.PhotoLibrary, null, Modifier.size(SenkoIconSize.large)) }
                }
                Spacer(Modifier.width(8.dp))
                Text(stringResource(R.string.webapp_sheet_icon_pick), style = MaterialTheme.typography.bodyMedium)
            }
            Spacer(Modifier.height(16.dp))
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
                SenkoActionButton(stringResource(R.string.cancel), Icons.Outlined.Close, onDismiss, kind = SenkoActionKind.Secondary,
                    fillWidth = true, modifier = Modifier.weight(1f))
                SenkoActionButton(stringResource(R.string.webapp_sheet_cta), Icons.AutoMirrored.Outlined.AddToHomeScreen, ::save,
                    enabled = title.isNotBlank() && prepared != null && !saving, fillWidth = true, modifier = Modifier.weight(1f))
            }
        }
        SenkoPassingNoteHost(notes, Modifier.align(Alignment.BottomCenter).padding(bottom = SenkoSpace.s24))
      }
    }
}

@Composable
private fun IconOption(selected: Boolean, onClick: () -> Unit, content: @Composable () -> Unit) {
    val shape = RoundedCornerShape(SenkoRadius.md)
    Box(Modifier.size(SenkoControl.hitArea).background(MaterialTheme.colorScheme.surfaceContainer, shape)
        .border(if(selected) SenkoBorder.strong else SenkoBorder.regular, if(selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant, shape)
        .clickable(onClick = onClick), contentAlignment = Alignment.Center) { content() }
}

@Composable
private fun IconImage(choice: IconChoice, fallback: @Composable () -> Unit) {
    val context = LocalContext.current
    val bitmap by produceState<Bitmap?>(null, choice) { value = withContext(Dispatchers.IO) { readIcon(context, choice) } }
    val image = bitmap
    if (image == null) fallback() else Image(image.asImageBitmap(), null, Modifier.size(36.dp))
}

private fun parseHtmlTitle(file: File): String? = runCatching {
    val header = file.inputStream().use { input ->
        val bytes = ByteArray(64 * 1024)
        var count = 0
        while (count < bytes.size) {
            val read = input.read(bytes, count, bytes.size - count)
            if (read <= 0) break
            count += read
        }
        String(bytes, 0, count, Charsets.UTF_8)
    }
    Regex("<title\\b[^>]*>(.*?)</title\\s*>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
        .find(header)?.groupValues?.get(1)?.trim()?.takeIf { it.isNotEmpty() }
}.getOrNull()

private fun readIcon(context: Context, choice: IconChoice): Bitmap? = runCatching {
    fun stream() = when(choice) {
        is IconChoice.Preset -> null
        is IconChoice.Webpage -> File(choice.path).inputStream()
        is IconChoice.Gallery -> context.contentResolver.openInputStream(choice.uri)
    }
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    val header = stream() ?: return@runCatching null
    header.use { BitmapFactory.decodeStream(it, null, bounds) }
    val options = BitmapFactory.Options().apply { inSampleSize = 1 }
    while (bounds.outWidth / options.inSampleSize > 768 || bounds.outHeight / options.inSampleSize > 768) options.inSampleSize *= 2
    stream()?.use { BitmapFactory.decodeStream(it, null, options) }
}.getOrNull()

private fun renderIconBitmap(context: Context, choice: IconChoice, title: String): Bitmap {
    val image = Bitmap.createBitmap(192,192,Bitmap.Config.ARGB_8888)
    val canvas = Canvas(image)
    // style: exception (Document and canvas content: the generated launcher icon's own blue backing, drawn into the shortcut bitmap)
    canvas.drawColor(android.graphics.Color.rgb(59,130,246))
    val source = readIcon(context, choice)
    if (source != null) {
        canvas.drawBitmap(source, null, RectF(0f,0f,192f,192f), Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
        source.recycle()
    } else {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = android.graphics.Color.WHITE; textSize = 96f; typeface = Typeface.DEFAULT_BOLD; textAlign = Paint.Align.CENTER
        }
        val glyph = title.trim().take(1).uppercase().ifEmpty { "S" }
        canvas.drawText(glyph,96f,96f-(paint.ascent()+paint.descent())/2,paint)
    }
    return image
}
