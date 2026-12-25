package com.usesenko.app.peoplechat

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import androidx.exifinterface.media.ExifInterface
import java.io.File

/** Pictures go to a group chat smaller than the camera made them, so they arrive quickly. iOS twin: `slimmed`. */
object PeopleChatPictures {
    /** The longest side a sent picture keeps, and how hard it is pressed. */
    const val SENT_EDGE = 2048
    private const val SENT_QUALITY = 80
    /** The end of a made-smaller picture's name: a second try leaves it alone. */
    const val SLIM_SUFFIX = "-sent.jpg"
    private val SLIMMED = setOf("image/jpeg", "image/png", "image/webp", "image/heic")

    /**
     * [file] as it is sent: a picture as a JPEG no longer than [SENT_EDGE] on a side, in place of the original, which
     * is removed. Anything else, a picture with see-through parts, one already made smaller, and one that would not
     * come out smaller are returned as they are.
     */
    fun slimmed(file: PeopleChatSenkoFile): PeopleChatSenkoFile {
        if (file.mime !in SLIMMED || file.file.name.endsWith(SLIM_SUFFIX)) return file
        val path = file.file.path
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return file
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= SENT_EDGE) sample *= 2
        val decoded = runCatching { BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample }) }.getOrNull() ?: return file
        if (decoded.hasAlpha() && file.mime != "image/jpeg") { decoded.recycle(); return file }
        val turned = upright(decoded, path)
        val target = File(file.file.parentFile, file.file.nameWithoutExtension + SLIM_SUFFIX)
        val written = runCatching { target.outputStream().use { turned.compress(Bitmap.CompressFormat.JPEG, SENT_QUALITY, it) } }.getOrDefault(false)
        turned.recycle()
        if (!written || target.length() == 0L || target.length() >= file.file.length()) { target.delete(); return file }
        file.file.delete()
        return PeopleChatSenkoFile(file.name.substringBeforeLast('.', file.name) + ".jpg", "image/jpeg", target)
    }

    /** The picture the way up the camera meant, no longer than [SENT_EDGE] on a side. */
    private fun upright(picture: Bitmap, path: String): Bitmap {
        val orientation = runCatching {
            ExifInterface(path).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        }.getOrDefault(ExifInterface.ORIENTATION_NORMAL)
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> { matrix.postRotate(90f); matrix.postScale(-1f, 1f) }
            ExifInterface.ORIENTATION_TRANSVERSE -> { matrix.postRotate(270f); matrix.postScale(-1f, 1f) }
        }
        val longest = maxOf(picture.width, picture.height)
        if (longest > SENT_EDGE) (SENT_EDGE.toFloat() / longest).let { matrix.postScale(it, it) }
        if (matrix.isIdentity) return picture
        return Bitmap.createBitmap(picture, 0, 0, picture.width, picture.height, matrix, true).also { if (it !== picture) picture.recycle() }
    }
}
