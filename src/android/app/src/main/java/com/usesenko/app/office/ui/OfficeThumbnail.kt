package com.usesenko.app.office.ui

import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.util.LruCache
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.usesenko.app.office.docs.core.DocsEngine
import com.usesenko.app.office.sheets.core.SheetsEngine
import com.usesenko.app.office.sheets.SheetFiles
import com.usesenko.app.decks.DeckSession
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONObject
import java.io.File
import java.nio.ByteBuffer
import com.usesenko.app.ui.theme.SenkoIconSize

/** Bounded, read-only first-page previews. One engine at a time, never on the UI thread. */
private object OfficePreviews {
    val lock = Mutex()
    val images = object : LruCache<String, Bitmap>(8 * 1024 * 1024) {
        override fun sizeOf(key: String, value: Bitmap) = value.allocationByteCount
    }
    suspend fun load(file: File, modified: Long, cacheDir: File): Bitmap? = withContext(Dispatchers.IO) {
        val key = "${file.path}|$modified|${file.length()}"
        images.get(key)?.let { return@withContext it }
        lock.withLock {
            images.get(key)?.let { return@withLock it }
            ensureActive()
            if (file.length() !in 1..(32L shl 20)) return@withLock null
            val image = try {
                val bytes = file.readBytes()
                when {
                    file.extension.equals("deckcraft", true) -> DeckSession.open(bytes, file.name).use {
                        val png = it.call(8, JSONObject().put("slide", 0).put("maxSide", 320).put("edit", false).toString().toByteArray())
                        BitmapFactory.decodeByteArray(png, 0, png.size)
                    }
                    SheetFiles.isSheet(file.name) -> SheetsEngine.open(file.name, bytes).use {
                        // Limit the preview to a useful first-page region, not a whole-workbook PDF.
                        val pdf = it.save("{\"format\":\"pdf\",\"sheet\":0,\"range\":\"A1:H18\",\"fit\":\"page\"}").bytes
                        val temp = File.createTempFile("office-preview-", ".pdf", cacheDir)
                        try {
                            temp.writeBytes(pdf)
                            ParcelFileDescriptor.open(temp, ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
                                PdfRenderer(fd).use { renderer ->
                                    if (renderer.pageCount == 0) null else renderer.openPage(0).use { page ->
                                        Bitmap.createBitmap(240, (240f * page.height / page.width).toInt().coerceIn(1, 480), Bitmap.Config.ARGB_8888).apply {
                                            eraseColor(android.graphics.Color.WHITE)
                                            page.render(this, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                        }
                                    }
                                }
                            }
                        } finally { temp.delete() }
                    }
                    else -> DocsEngine.open(file.name, bytes).use {
                        val raster = it.raster(0, 0.0, 0.0, 612.0, 792.0, 0.4)
                        Bitmap.createBitmap(raster.width, raster.height, Bitmap.Config.ARGB_8888).apply {
                            copyPixelsFromBuffer(ByteBuffer.wrap(raster.pixels))
                        }
                    }
                }
            } catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) { null }
            image?.also { images.put(key, it) }
        }
    }
}

/** True when the bitmap is one flat, light color (an empty page or slide). */
internal fun Bitmap.isBlankPage(): Boolean {
    val small = Bitmap.createScaledBitmap(this, 8, 8, true)
    var low = 255; var high = 0
    for (y in 0 until 8) for (x in 0 until 8) {
        val c = small.getPixel(x, y)
        val luma = (((c shr 16) and 0xff) * 299 + ((c shr 8) and 0xff) * 587 + (c and 0xff) * 114) / 1000
        low = minOf(low, luma); high = maxOf(high, luma)
    }
    if (small !== this) small.recycle()
    return low > 225 && high - low < 12
}

@Composable
internal fun OfficeThumbnail(file: File, modified: Long, fallback: ImageVector) {
    val cacheDir = LocalContext.current.cacheDir
    var image by remember(file.path, modified) { mutableStateOf<Bitmap?>(null) }
    // A page with nothing on it carries no information and glares on the dark surface; it shows the
    // document type instead. Pages with content keep their own colors.
    LaunchedEffect(file.path, modified) { image = OfficePreviews.load(file, modified, cacheDir)?.takeUnless { it.isBlankPage() } }
    Box(Modifier.size(width = 64.dp, height = 60.dp).clip(RoundedCornerShape(SenkoRadius.sm))
        .background(MaterialTheme.colorScheme.surfaceContainer).border(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(SenkoRadius.sm)).padding(7.dp),
        contentAlignment = Alignment.Center) {
        // The page keeps its own colors; a hairline frame and inset keep a blank white page
        // from reading as a bright block on the dark surface.
        image?.let { Image(it.asImageBitmap(), null, Modifier.clip(RoundedCornerShape(SenkoRadius.xs))
            .border(SenkoBorder.hairline, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(SenkoRadius.xs)), contentScale = ContentScale.Fit) }
            ?: Icon(fallback, null, Modifier.size(SenkoIconSize.large), tint = MaterialTheme.colorScheme.onSurface)
    }
}
