package com.usesenko.app.ui.preview

import com.usesenko.app.ui.components.SenkoCircleTone
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoIconButton
import android.content.Context
import android.net.Uri
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.Canvas
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.res.painterResource
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.material.icons.outlined.SportsEsports
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.security.MessageDigest
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.outlined.PushPin
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.TableChart
import androidx.compose.material.icons.outlined.Slideshow
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.vectorResource
import androidx.compose.material.icons.outlined.Check
import com.usesenko.app.ui.components.SenkoActionArrangement
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.LocalSenkoPalette
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import org.json.JSONArray
import org.json.JSONObject
import com.usesenko.app.ui.components.SenkoMenuItem

internal data class PinnedArtifact(val url: String, val title: String)

/**
 * After a chat is deleted: pins on files that were kept follow them to their new place, and pins
 * on anything else that was in the chat's folder go away.
 */
internal fun pinsAfterChatDeleted(context: Context, chatDir: File, moves: List<Pair<File, File>>) {
    val prefs = context.getSharedPreferences("pinned_artifacts", Context.MODE_PRIVATE)
    val array = runCatching { JSONArray(prefs.getString("items", "[]")) }.getOrNull() ?: return
    fun canonical(file: File) = runCatching { file.canonicalPath }.getOrDefault(file.absolutePath)
    val gone = canonical(chatDir) + "/"
    val moved = moves.map { (from, to) -> canonical(from) to canonical(to) }
    var changed = false
    val updated = JSONArray()
    for (index in 0 until array.length()) {
        val item = array.optJSONObject(index) ?: continue
        val path = Uri.parse(item.optString("url")).takeIf { it.scheme == "file" }?.path?.let { canonical(File(it)) }
        if (path == null) { updated.put(item); continue }
        val move = moved.firstOrNull { (from, _) -> path == from || path.startsWith("$from/") }
        when {
            move != null -> {
                val target = move.second + path.removePrefix(move.first)
                updated.put(JSONObject(item.toString()).put("url", Uri.fromFile(File(target)).toString()))
                changed = true
            }
            path.startsWith(gone) -> changed = true
            else -> updated.put(item)
        }
    }
    if (!changed) return
    prefs.edit().putString("items", updated.toString()).apply()
    com.usesenko.app.widget.ArtifactsWidgetProvider.refresh(context.applicationContext)
}

internal class ArtifactStore(context: Context) {
    private val appContext = context.applicationContext
    private val prefs = context.getSharedPreferences("pinned_artifacts", Context.MODE_PRIVATE)
    var items by mutableStateOf(read())
        private set
    private fun read(): List<PinnedArtifact> = runCatching {
        val array = JSONArray(prefs.getString("items", "[]"))
        (0 until array.length()).map { array.getJSONObject(it) }
            .map { PinnedArtifact(it.getString("url"), it.getString("title")) }
    }.getOrDefault(emptyList())
    private val listener = android.content.SharedPreferences.OnSharedPreferenceChangeListener { _, _ -> items = read() }
    fun observe() { items = read(); prefs.registerOnSharedPreferenceChangeListener(listener) }
    fun close() { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    fun toggle(url: String, title: String) {
        if (Uri.parse(url).scheme !in listOf("file", "http", "https")) return
        val current = read()
        val updated = if (current.any { it.url == url }) current.filterNot { it.url == url }
            else listOf(PinnedArtifact(url, title.ifBlank { Uri.parse(url).lastPathSegment ?: appContext.getString(R.string.artifact_untitled) })) + current
        prefs.edit().putString("items", JSONArray().apply {
            updated.forEach { put(JSONObject().put("url", it.url).put("title", it.title)) }
        }.toString()).apply()
        items = updated
        com.usesenko.app.widget.ArtifactsWidgetProvider.refresh(appContext)
    }
}

@Composable
internal fun rememberArtifactStore(): ArtifactStore {
    val context = LocalContext.current.applicationContext
    val store = remember(context) { ArtifactStore(context) }
    DisposableEffect(store) { store.observe(); onDispose { store.close() } }
    return store
}

/**
 * Pins the page to Home, or unpins it. [overGlass] is the full-screen preview's form, drawn white over its black media
 * circle (the overlay sets the white through LocalContentColor); the sheet's form is a [SenkoIconButton].
 */
@Composable
// style: exception (Style composition: the sheet's pin is a SenkoIconButton; the full-screen form is PinOverGlass)
internal fun ArtifactPinButton(url: String, title: String, holder: WebViewHolder? = null, overGlass: Boolean = false) {
    val store = rememberArtifactStore()
    val pinned = store.items.any { it.url == url }
    val context = LocalContext.current
    LaunchedEffect(holder, holder?.isLoading, pinned) {
        if (pinned && holder != null && !holder.isLoading) {
            kotlinx.coroutines.delay(600)
            ArtifactPreviews.capture(context, url, holder)
        }
    }
    // Pinned as the page is when tapped: a local page only as a file its folder still serves.
    val toggle = { store.toggle(holder?.safeUrl() ?: url, title) }
    val pinnable = Uri.parse(url).scheme in listOf("file", "http", "https")
    val label = stringResource(if (pinned) R.string.artifact_unpin_from_home else R.string.artifact_pin_to_home)
    if (!overGlass) {
        SenkoCircleButton(if (pinned) Icons.Filled.PushPin else Icons.Outlined.PushPin, label, toggle, enabled = pinnable,
            tone = if (pinned) SenkoCircleTone.Ember else SenkoCircleTone.Ink)
        return
    }
    PinOverGlass(pinned, label, pinnable, toggle)
}

/** The full-screen preview's pin: drawn white over its black media circle (the overlay sets LocalContentColor). */
@Composable
private fun PinOverGlass(pinned: Boolean, label: String, enabled: Boolean, onClick: () -> Unit) {
    // style: exception (Camera and media overlays: the pin over the full-screen preview, white through LocalContentColor)
    IconButton(onClick = onClick, enabled = enabled) {
        Icon(if (pinned) Icons.Filled.PushPin else Icons.Outlined.PushPin, label,
            tint = if (pinned) MaterialTheme.colorScheme.primary else LocalContentColor.current)
    }
}

internal object ArtifactPreviews {
    fun id(url: String): String = MessageDigest.getInstance("SHA-256").digest(url.toByteArray()).joinToString("") { "%02x".format(it) }
    fun file(context: Context, url: String): File = File(context.filesDir, "artifact_previews/${id(url)}.jpg")
    suspend fun capture(context: Context, url: String, holder: WebViewHolder) {
        val web = holder.webView
        if (web.width <= 0 || web.height <= 0) return
        val bitmap = runCatching {
            val width = 480
            val height = (web.height.toFloat() / web.width * width).toInt().coerceIn(1, 960)
            android.graphics.Bitmap.createBitmap(width, height, android.graphics.Bitmap.Config.ARGB_8888).also { image ->
                val canvas = android.graphics.Canvas(image)
                canvas.drawColor(android.graphics.Color.WHITE)
                canvas.scale(width.toFloat() / web.width, width.toFloat() / web.width)
                web.draw(canvas)
            }
        }.getOrNull() ?: return
        withContext(Dispatchers.IO) {
            runCatching {
                val target = file(context, url)
                target.parentFile?.mkdirs()
                target.outputStream().use { bitmap.compress(android.graphics.Bitmap.CompressFormat.JPEG, 82, it) }
            }
        }
        bitmap.recycle()
        com.usesenko.app.widget.ArtifactsWidgetProvider.refresh(context)
    }
}

@OptIn(ExperimentalFoundationApi::class, ExperimentalMaterial3Api::class)
@Composable
internal fun HomeArtifacts(store: ArtifactStore = rememberArtifactStore()) {
    var opened by remember { mutableStateOf<PinnedArtifact?>(null) }
    var showingAll by remember { mutableStateOf(false) }
    var refresh by remember { mutableIntStateOf(0) }
    if (store.items.isNotEmpty()) {
        Column {
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            Row(Modifier.fillMaxWidth().padding(top = SenkoSpace.s4), horizontalArrangement = Arrangement.End) {
                SenkoActionButton(stringResource(R.string.home_artifacts_view_all), ImageVector.vectorResource(R.drawable.home_chevron),
                    { showingAll = true }, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                    arrangement = SenkoActionArrangement.Forward, fullWidth = false)
            }
            val columns = if (androidx.compose.ui.platform.LocalDensity.current.fontScale >= 1.5f) 2 else 4
            store.items.take(4).chunked(columns).forEach { row ->
                Row(Modifier.padding(top = 5.dp, bottom = 12.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    row.forEach { item ->
                        key(item.url) {
                            ArtifactIcon(item, Modifier.weight(1f), open = { opened = item }, remove = { store.toggle(item.url, item.title) })
                        }
                    }
                    repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
                }
            }
        }
    }
    if (showingAll) {
        ModalBottomSheet(onDismissRequest = { showingAll = false }, containerColor = MaterialTheme.colorScheme.background,
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            Column(Modifier.fillMaxWidth().padding(horizontal = 22.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.artifact_widget_name), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
                    SenkoActionButton(stringResource(R.string.done), Icons.Outlined.Check, { showingAll = false },
                        kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                }
                LazyColumn(contentPadding = PaddingValues(vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    items(store.items.chunked(2), key = { it.first().url }) { row ->
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            row.forEach { item ->
                                ArtifactCard(item, refresh, Modifier.weight(1f),
                                    open = { showingAll = false; opened = item }, remove = { store.toggle(item.url, item.title) })
                            }
                            if (row.size == 1) Spacer(Modifier.weight(1f))
                        }
                    }
                }
            }
        }
    }
    opened?.let { item ->
        val holder = rememberWebViewHolder(item.url, fromRecord = false)
        DisposableEffect(holder) { onDispose { holder.destroy() } }
        WebPreviewBottomSheet(holder, onDismiss = { opened = null; refresh++ }, fallbackTitle = item.title)
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ArtifactIcon(item: PinnedArtifact, modifier: Modifier, open: () -> Unit, remove: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val uri = Uri.parse(item.url)
    val extension = uri.lastPathSegment?.substringAfterLast('.', "")?.lowercase()
    val symbol = when (extension) {
        "xls", "xlsx", "csv", "ods" -> R.drawable.home_sheet
        "ppt", "pptx", "odp" -> R.drawable.home_slides
        "png", "jpg", "jpeg", "webp", "gif", "heic", "svg" -> R.drawable.home_photo
        "mp4", "mov", "webm" -> R.drawable.home_video
        "html", "htm" -> R.drawable.home_browser
        else -> if (uri.scheme == "file") R.drawable.home_doc else R.drawable.home_browser
    }
    val identity = LocalSenkoPalette.current
    val stripe = when (symbol) {
        R.drawable.home_sheet -> identity.sage
        R.drawable.home_slides -> identity.lilac
        R.drawable.home_photo -> identity.peach
        else -> identity.sand
    }
    Box(modifier) {
        Column(Modifier.fillMaxWidth().heightIn(min = 104.dp)
            .combinedClickable(onClick = open, onLongClick = { menu = true }, onLongClickLabel = stringResource(R.string.artifact_options))
            .semantics(mergeDescendants = true) { contentDescription = item.title },
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(Modifier.size(width = 46.dp, height = 57.dp), contentAlignment = Alignment.Center) {
                HomeArtifactPaper(stripe, Modifier.matchParentSize())
                Icon(painterResource(symbol), null, Modifier.offset(y = 2.dp).size(SenkoIconSize.large), tint = MaterialTheme.colorScheme.onSurface)
            }
            Text(item.title, style = SenkoType.micro,
                color = MaterialTheme.colorScheme.onSurface, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        SenkoMenu(expanded = menu, onDismissRequest = { menu = false }) {
            SenkoMenuItem(
                stringResource(R.string.tasks_remove_from_home),
                onClick = { menu = false; remove() },
                icon = Icons.Outlined.DeleteOutline,
            )
        }
    }
}

/** The folded file and its small type marker come directly from the approved Home mock. */
@Composable
private fun HomeArtifactPaper(accent: Color, modifier: Modifier) {
    val surface = MaterialTheme.colorScheme.surfaceContainer
    val paper = MaterialTheme.colorScheme.background
    val rule = MaterialTheme.colorScheme.outlineVariant
    Canvas(modifier) {
        with(drawContext.canvas) {
            save()
            scale(size.width / 46f, size.height / 57f)
            val outline = Path().apply {
                moveTo(4f, .5f); lineTo(34f, .5f)
                quadraticTo(45.5f, .5f, 45.5f, 12f); lineTo(45.5f, 52.5f)
                quadraticTo(45.5f, 56.5f, 41.5f, 56.5f); lineTo(4.5f, 56.5f)
                quadraticTo(.5f, 56.5f, .5f, 52.5f); lineTo(.5f, 4.5f)
                quadraticTo(.5f, .5f, 4f, .5f); close()
            }
            drawPath(outline, surface); drawPath(outline, rule, style = Stroke(1f))
            val fold = Path().apply {
                moveTo(34.5f, .5f); lineTo(34.5f, 10.5f)
                quadraticTo(34.5f, 12f, 36f, 12f); lineTo(45.5f, 12f)
                quadraticTo(45.5f, .5f, 34.5f, .5f); close()
            }
            drawPath(fold, paper); drawPath(fold, rule, style = Stroke(1f))
            drawRoundRect(accent, androidx.compose.ui.geometry.Offset(9f, 46f), androidx.compose.ui.geometry.Size(28f, 3f), androidx.compose.ui.geometry.CornerRadius(1.5f))
            restore()
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ArtifactCard(item: PinnedArtifact, refresh: Int, modifier: Modifier, open: () -> Unit, remove: () -> Unit) {
    val context = LocalContext.current
    var menu by remember { mutableStateOf(false) }
    val preview by produceState<android.graphics.Bitmap?>(null, item.url, refresh) {
        value = withContext(Dispatchers.IO) { android.graphics.BitmapFactory.decodeFile(ArtifactPreviews.file(context, item.url).path) }
    }
    val game = listOf("chess", "bird", "game", "snake", "tetris").any { item.title.contains(it, ignoreCase = true) }
    val local = item.url.startsWith("file:")
    // One tone per kind, as before Style 1.0: game `success` (green), local page ember, web page `onSurfaceVariant`
    // (the palette has no blue token).
    val tint = if (game) LocalSenkoPalette.current.success else if (local) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
    val symbol = if (game) Icons.Outlined.SportsEsports else if (local) Icons.Outlined.Code else Icons.Outlined.Language
    Box(modifier) {
        Column(Modifier.fillMaxWidth().senkoCard(large = true)
            .combinedClickable(onClick = open, onLongClick = { menu = true }, onLongClickLabel = stringResource(R.string.artifact_options))) {
            Box(Modifier.fillMaxWidth().aspectRatio(1.6f).background(tint.copy(alpha = 0.12f)), contentAlignment = Alignment.Center) {
                if (preview != null) Image(preview!!.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, alignment = Alignment.TopCenter)
                else Icon(symbol, null, Modifier.size(SenkoIconSize.display), tint = tint)
            }
            Row(Modifier.padding(SenkoSpace.s12), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                Icon(symbol, null, Modifier.size(SenkoIconSize.control), tint = tint)
                Text(item.title, style = MaterialTheme.typography.titleSmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
        SenkoMenu(expanded = menu, onDismissRequest = { menu = false }) {
            SenkoMenuItem(
                stringResource(R.string.tasks_remove_from_home),
                onClick = { menu = false; remove() },
                icon = Icons.Outlined.DeleteOutline,
            )
        }
    }
}
