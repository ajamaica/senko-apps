package com.usesenko.app.sandbox.offload

import android.content.ContentUris
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import com.usesenko.app.sandbox.NativeOffloadRequest
import org.json.JSONObject
import java.io.File

internal class PhotosExport(private val context: Context) {
    private data class Asset(val collection: Uri, val name: String?, val width: Long, val height: Long, val video: Boolean)

    fun export(args: OffloadArgs, request: NativeOffloadRequest): com.usesenko.app.sandbox.NativeOffloadResult {
        val id = args.getLong("id") ?: return photosUsage("export: --id <asset_id> is required")
        val size = (args.get("size") ?: "original").lowercase()
        if (size !in setOf("thumb", "medium", "original")) return photosUsage("export: --size must be thumb|medium|original")
        val asset = lookup(id) ?: return photosError("not_found", "No asset with id=$id (already deleted, or not visible to this app).", fields = JSONObject().put("id", id))
        if (asset.video && size != "original") return photosError("not_supported", "Video thumbnail exports are not supported. Use --size original.", fields = JSONObject().put("id", id))
        return try {
            val directory = if (request.sessionId != null) File(context.filesDir, "senko-sessions/${request.sessionId}/offloads") else File(context.filesDir, "photos-export")
            directory.mkdirs()
            val safeName = (asset.name ?: "export").replace(Regex("[^A-Za-z0-9._-]"), "_")
            val name = if (size == "original") "${id}_$safeName" else "${id}_${size}_$safeName.jpg"
            val file = File(directory, name)
            val stream = context.contentResolver.openInputStream(ContentUris.withAppendedId(asset.collection, id)) ?: error("Could not open source asset stream")
            stream.use { input ->
                if (size == "original" || asset.video) file.outputStream().use { input.copyTo(it) }
                else {
                    val bytes = input.readBytes()
                    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
                    val limit = if (size == "thumb") 256 else 1024
                    var sample = 1
                    while (maxOf(options.outWidth, options.outHeight) / (sample * 2) > limit) sample *= 2
                    options.inJustDecodeBounds = false; options.inSampleSize = sample
                    val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options) ?: error("Failed to decode source image")
                    val edge = maxOf(decoded.width, decoded.height)
                    val bitmap = if (edge > limit) Bitmap.createScaledBitmap(decoded,
                        (decoded.width.toDouble() * limit / edge).toInt(), (decoded.height.toDouble() * limit / edge).toInt(), true) else decoded
                    file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 85, it) }
                }
            }
            val result = JSONObject().put("id", id).put("host_path", file.absolutePath).put("size_bytes", file.length())
                .put("media_type", if (asset.video) "video" else "photo").put("width", asset.width).put("height", asset.height)
                .put("export_size", size).put("format", if (size == "original") "original" else "jpeg")
            if (request.sessionId != null) result.put("linux_path", "/var/senko/offloads/$name").put("senko_url", "senko://offloads/$name")
                .put("note", "Exported into this chat's offloads dir. Use `linux_path` from shell tools, or `senko_url` with senko-open to preview it in chat.")
            else result.put("note", "No chat session for this offload (interactive terminal), so the export went to app-private storage: `host_path` is NOT reachable from the Linux sandbox and senko-open cannot open it. Run the export from a chat to get a /var/senko/offloads path.")
            photosJson(result)
        } catch (failure: Exception) {
            photosError("export_failed", failure.message ?: failure.toString(), fields = JSONObject().put("id", id))
        }
    }

    private fun lookup(id: Long): Asset? {
        for ((video, uri) in listOf(false to photoCollection, true to videoCollection)) {
            context.contentResolver.query(uri, arrayOf("_display_name", "mime_type", "width", "height"), "_id = ?", arrayOf(id.toString()), null)?.use {
                if (it.moveToFirst()) return Asset(uri, it.getString(it.getColumnIndexOrThrow("_display_name")), it.photoLong("width"), it.photoLong("height"), video)
            }
        }
        return null
    }
}
