package com.usesenko.app.debug

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import kotlin.coroutines.resume

/** In-memory screenshots, ordered by capture completion and retained until eviction. */
object DebugScreenshotRing {
    data class Entry(val id: Int, val label: String, val timestamp: Long, val pngBytes: ByteArray)

    private val retained = java.util.ArrayDeque<Entry>(16)
    private var nextId = 1

    fun list(): List<Entry> = synchronized(retained) { retained.toList() }

    fun get(id: Int?): Entry? = synchronized(retained) {
        if (id == null) retained.peekLast() else retained.firstOrNull { it.id == id }
    }

    fun clearAll(): Int = synchronized(retained) {
        val count = retained.size
        retained.clear()
        count
    }

    suspend fun capture(activity: Activity, label: String, scale: Float): Entry = withContext(Dispatchers.Main) {
        val view = activity.window.decorView.rootView
        val width = (view.width * scale).toInt().coerceAtLeast(1)
        val height = (view.height * scale).toInt().coerceAtLeast(1)
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val pendingCopy = AtomicBoolean(false)
        val released = AtomicBoolean(false)
        fun releaseBitmap() { if (released.compareAndSet(false, true)) bitmap.recycle() }
        try {
            val copied = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                suspendCancellableCoroutine<Boolean> { continuation ->
                    pendingCopy.set(true)
                    try {
                        PixelCopy.request(activity.window, bitmap, { result ->
                            pendingCopy.set(false)
                            if (continuation.isActive) continuation.resume(result == PixelCopy.SUCCESS)
                            else releaseBitmap()
                        }, Handler(Looper.getMainLooper()))
                    } catch (failure: Exception) {
                        pendingCopy.set(false)
                        if (!continuation.isActive) releaseBitmap()
                        else if (failure is IllegalArgumentException) continuation.resume(false)
                        else continuation.resumeWithException(failure)
                    }
                }
            } else false
            if (!copied) {
                val canvas = Canvas(bitmap)
                canvas.scale(scale, scale)
                view.draw(canvas)
            }
            val bytes = withContext(Dispatchers.Default) {
                ByteArrayOutputStream().use { stream ->
                    bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream)
                    stream.toByteArray()
                }
            }
            synchronized(retained) {
                Entry(nextId++, label, System.currentTimeMillis(), bytes).also {
                    if (retained.size == 16) retained.removeFirst()
                    retained.addLast(it)
                }
            }
        } finally {
            // PixelCopy may still be writing after coroutine cancellation. Its callback
            // owns cleanup until it returns, so cancellation never recycles an active target.
            if (!pendingCopy.get()) releaseBitmap()
        }
    }

    fun summary(entry: Entry): JSONObject = JSONObject().put("id", entry.id)
        .put("label", entry.label).put("timestamp", entry.timestamp).put("size", entry.pngBytes.size)

    fun listJson(): JSONObject {
        val snapshot = list()
        return JSONObject().put("count", snapshot.size).put("entries", JSONArray().apply {
            snapshot.forEach { put(summary(it)) }
        })
    }
}
