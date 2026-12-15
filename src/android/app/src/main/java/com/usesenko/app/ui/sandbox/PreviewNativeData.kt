package com.usesenko.app.ui.sandbox

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.Build
import android.os.ParcelFileDescriptor
import androidx.core.graphics.drawable.toBitmap
import java.io.File
import java.io.Closeable
import kotlin.math.sqrt

internal data class PreviewPackage(val label: String?, val id: String, val version: String?, val icon: Bitmap?)

internal fun inspectPreviewPackage(context: Context, file: File): PreviewPackage? = runCatching {
    val manager = context.packageManager
    val info = manager.getPackageArchiveInfo(file.path, 0) ?: return null
    val app = info.applicationInfo?.apply { sourceDir = file.path; publicSourceDir = file.path }
    val code = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else {
        @Suppress("DEPRECATION") val legacy = info.versionCode.toLong(); legacy
    }
    PreviewPackage(app?.let { runCatching { manager.getApplicationLabel(it).toString() }.getOrNull() },
        info.packageName, info.versionName?.let { "$it ($code)" },
        app?.let { runCatching { manager.getApplicationIcon(it).toBitmap(72, 72) }.getOrNull() })
}.getOrNull()

/** One owner, one page at a time, including on older Android versions. */
internal class PreviewPdf(file: File) : Closeable {
    private val renderer: PdfRenderer
    private var closed = false
    val pages: Int
    init {
        val descriptor = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        renderer = try { PdfRenderer(descriptor) } catch (error: Throwable) { descriptor.close(); throw error }
        pages = minOf(renderer.pageCount, 50)
    }
    @Synchronized fun render(index: Int): Bitmap {
        check(!closed)
        return renderer.openPage(index).use { page ->
            val scale = minOf(1600.0 / page.width, sqrt(2_560_000.0 / (page.width.toDouble() * page.height)))
            val bitmap = Bitmap.createBitmap(maxOf(1, (page.width * scale).toInt()), maxOf(1, (page.height * scale).toInt()), Bitmap.Config.ARGB_8888)
            try { bitmap.eraseColor(Color.WHITE); page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY); bitmap }
            catch (error: Throwable) { bitmap.recycle(); throw error }
        }
    }
    @Synchronized override fun close() { if (!closed) { closed = true; renderer.close() } }
}
