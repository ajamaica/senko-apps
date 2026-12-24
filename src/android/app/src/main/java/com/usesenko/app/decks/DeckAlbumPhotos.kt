package com.usesenko.app.decks

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.provider.OpenableColumns
import com.usesenko.app.decks.office.SlideAlbum
import java.io.ByteArrayOutputStream

/**
 * Photo Album's photos as the engine takes them ([SlideAlbum]): each picked picture decoded near the size it is sent at,
 * scaled so its long side is at most 1600 px and written as a JPEG; no more than 24, and none after 10 MB. A picture
 * that can't be decoded is left out. Worker thread.
 */
internal object DeckAlbumPhotos {
    fun read(resolver: ContentResolver, uris: List<Uri>): List<SlideAlbum.Photo> {
        val photos = mutableListOf<SlideAlbum.Photo>()
        var total = 0L
        for ((index, uri) in uris.withIndex()) {
            if (photos.size >= SlideAlbum.MAX_PHOTOS || total >= SlideAlbum.MAX_BYTES) break
            val jpeg = runCatching { jpeg(resolver, uri) }.getOrNull() ?: continue
            photos += SlideAlbum.Photo(SlideAlbum.name(displayName(resolver, uri), index), jpeg)
            total += jpeg.size
        }
        return photos
    }

    private fun displayName(resolver: ContentResolver, uri: Uri): String? = runCatching {
        resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
    }.getOrNull()

    private fun jpeg(resolver: ContentResolver, uri: Uri): ByteArray? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        val options = BitmapFactory.Options().apply { inSampleSize = SlideAlbum.sampleSize(bounds.outWidth, bounds.outHeight) }
        val decoded = resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) } ?: return null
        val (width, height) = SlideAlbum.scaled(decoded.width, decoded.height)
        val scaled = if (width == decoded.width && height == decoded.height) decoded else Bitmap.createScaledBitmap(decoded, width, height, true)
        // A JPEG has no transparency: a see-through picture goes onto white, not black.
        val flat = if (scaled.hasAlpha()) Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { paper ->
            android.graphics.Canvas(paper).apply { drawColor(android.graphics.Color.WHITE); drawBitmap(scaled, 0f, 0f, null) }
        } else scaled
        val output = ByteArrayOutputStream()
        flat.compress(Bitmap.CompressFormat.JPEG, SlideAlbum.JPEG_QUALITY, output)
        for (bitmap in setOf(decoded, scaled, flat)) bitmap.recycle()
        return output.toByteArray()
    }
}
