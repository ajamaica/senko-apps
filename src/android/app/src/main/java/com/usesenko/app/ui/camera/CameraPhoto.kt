package com.usesenko.app.ui.camera

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.net.Uri
import androidx.exifinterface.media.ExifInterface
import com.usesenko.app.ui.chat.InputAttachment
import kotlinx.coroutines.Dispatchers
import com.google.android.gms.tasks.Task
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

internal data class CameraPhoto(val bitmap: Bitmap, val file: File) {
    fun attachment() = InputAttachment(fileName = file.name, uri = Uri.fromFile(file), mimeType = "image/jpeg", kind = InputAttachment.Kind.IMAGE)
}

/** Bound decoded memory, apply EXIF orientation, and persist a metadata-free JPEG. */
internal suspend fun prepareCameraPhoto(context: Context, uri: Uri): CameraPhoto = withContext(Dispatchers.IO) {
    val resolver = context.contentResolver
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    resolver.openInputStream(uri).use { BitmapFactory.decodeStream(it, null, bounds) }
    require(bounds.outWidth > 0 && bounds.outHeight > 0) { "Unreadable photo" }
    var sample = 1
    while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 2560) sample *= 2
    val decoded = resolver.openInputStream(uri).use {
        BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = sample })
    } ?: error("Unreadable photo")
    val exif = resolver.openInputStream(uri).use { requireNotNull(it); ExifInterface(it) }
    val transform = Matrix().apply {
        if (exif.isFlipped) postScale(-1f, 1f)
        postRotate(exif.rotationDegrees.toFloat())
    }
    val bitmap = Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, transform, true)
    if (bitmap !== decoded) decoded.recycle()
    persistCameraPhoto(context, bitmap)
}

/** Persists an already-oriented bitmap, such as an AR frame with its measurements drawn in. */
internal suspend fun persistCameraPhoto(context: Context, bitmap: Bitmap): CameraPhoto = withContext(Dispatchers.IO) {
    val dir = File(context.cacheDir, "camera-drafts").apply { mkdirs() }
    val file = File.createTempFile("photo-", ".jpg", dir)
    try {
        file.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.JPEG, 88, it)) }
        CameraPhoto(bitmap, file)
    } catch (error: Exception) {
        file.delete()
        bitmap.recycle()
        throw error
    }
}

/** Awaits a Play services task without blocking a thread. */
internal suspend fun <T> Task<T>.await(): T = suspendCancellableCoroutine { continuation ->
    addOnCompleteListener { task ->
        val error = task.exception
        when {
            task.isCanceled -> continuation.cancel()
            error != null -> continuation.resumeWithException(error)
            else -> continuation.resume(task.result)
        }
    }
}
