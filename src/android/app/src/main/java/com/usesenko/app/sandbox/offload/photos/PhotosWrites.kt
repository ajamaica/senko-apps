package com.usesenko.app.sandbox.offload

import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.os.Build
import android.os.Environment
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

internal class PhotosWrites(private val resolver: ContentResolver) {
    fun createAlbum(args: OffloadArgs): com.usesenko.app.sandbox.NativeOffloadResult {
        val name = args.get("name") ?: return photosUsage("create-album: --name <name> is required")
        return photosJson(JSONObject().put("created", false).put("name", name).put("warning", "android_implicit_album")
            .put("message", "Android MediaStore creates album buckets implicitly on first file insert. Use `android-photos import --path <file> --album-name '$name'` to create '$name' as a side-effect of saving a file. The bucket id is assigned by the system at that point."))
    }

    fun favorite(args: OffloadArgs): com.usesenko.app.sandbox.NativeOffloadResult {
        val id = args.getLong("id") ?: return photosUsage("favorite: --id <asset_id> is required")
        if (Build.VERSION.SDK_INT < 30) return photosError("not_supported", "Favorite flag requires Android 11 (API 30) or later. This device runs API ${Build.VERSION.SDK_INT}.")
        var collection = photoCollection
        var current: Boolean? = null
        for (uri in listOf(photoCollection, videoCollection)) {
            current = resolver.query(uri, arrayOf("is_favorite"), "_id = ?", arrayOf(id.toString()), null)?.use {
                if (it.moveToFirst()) it.photoLong("is_favorite") == 1L else null
            }
            if (current != null) { collection = uri; break }
        }
        val wasFavorite = current ?: return photosError("not_found", "No asset with id=$id.", fields = JSONObject().put("id", id))
        return try {
            val count = resolver.update(ContentUris.withAppendedId(collection, id), ContentValues().apply { put("is_favorite", if (wasFavorite) 0 else 1) }, null, null)
            photosJson(JSONObject().put("id", id).put("favorite", !wasFavorite).put("rows_updated", count))
        } catch (failure: SecurityException) {
            photosError("write_denied", "Android requires explicit user consent to modify another app's media. Open the asset in the system Photos app and toggle favorite there. Underlying: ${failure.message}", 77, JSONObject().put("id", id))
        }
    }

    fun delete(args: OffloadArgs): com.usesenko.app.sandbox.NativeOffloadResult {
        val input = args.get("ids") ?: return photosUsage("delete: --ids <id1,id2,...> is required")
        if (!args.hasFlag("confirm")) return photosUsage("delete: --confirm flag is required to delete assets")
        val ids = input.split(',').mapNotNull { it.trim().toLongOrNull()?.takeIf { n -> n > 0 } }
        if (ids.isEmpty()) return photosUsage("delete: --ids must contain at least one numeric id")
        val deleted = JSONArray(); val failed = JSONArray()
        for (id in ids) {
            try {
                val values = arrayOf(id.toString())
                val count = resolver.delete(photoCollection, "_id = ?", values)
                if (count > 0 || resolver.delete(videoCollection, "_id = ?", values) > 0) deleted.put(id)
                else failed.put(JSONObject().put("id", id).put("error", "not_found").put("message", "No asset with this id"))
            } catch (failure: Exception) {
                failed.put(JSONObject().put("id", id).put("error", if (failure is SecurityException) "write_denied" else "delete_failed").put("message", failure.message))
            }
        }
        val output = JSONObject().put("deleted_count", deleted.length()).put("deleted_ids", deleted).put("requested_count", ids.size)
        if (failed.length() > 0) output.put("failed", failed)
        return photosJson(output)
    }

    fun importFile(args: OffloadArgs, request: com.usesenko.app.sandbox.NativeOffloadRequest): com.usesenko.app.sandbox.NativeOffloadResult {
        val path = args.get("path") ?: args.positional.getOrNull(1) ?: return photosUsage("import: a file path is required (positional or --path <file>)")
        // Paths come from inside the sandbox, so map them to the host file first.
        val file = request.runtime?.job?.file(path) ?: File(path)
        if (!file.isFile) return photosError("no_file", "Source file does not exist or is not a regular file.", fields = JSONObject().put("path", path))
        val mime = when (file.extension.lowercase()) {
            "jpg", "jpeg" -> "image/jpeg"
            "png" -> "image/png"
            "webp" -> "image/webp"
            "heic" -> "image/heic"
            "gif" -> "image/gif"
            "mp4", "m4v" -> "video/mp4"
            "mov" -> "video/quicktime"
            "mkv" -> "video/x-matroska"
            "webm" -> "video/webm"
            "3gp" -> "video/3gpp"
            else -> "image/*"
        }
        val video = mime.startsWith("video/")
        val album = args.get("album-name")
        var inserted: android.net.Uri? = null
        return try {
            val values = ContentValues().apply {
                put("_display_name", file.name); put("mime_type", mime)
                if (Build.VERSION.SDK_INT >= 29) {
                    val directory = if (video) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES
                    put("relative_path", directory + if (album == null) "" else "/" + album.replace('/', '_'))
                    put("is_pending", 1)
                }
            }
            val uri = resolver.insert(if (video) videoCollection else photoCollection, values)
                ?: return photosError("insert_failed", "ContentResolver.insert returned null")
            inserted = uri
            val output = resolver.openOutputStream(uri) ?: error("openOutputStream returned null")
            output.use { target -> file.inputStream().use { it.copyTo(target) } }
            if (Build.VERSION.SDK_INT >= 29) resolver.update(uri, ContentValues().apply { put("is_pending", 0) }, null, null)
            photosJson(JSONObject().put("id", ContentUris.parseId(uri)).put("media_type", if (video) "video" else "photo")
                .put("mime_type", mime).put("name", file.name).put("size_bytes", file.length()).apply { if (album != null) put("album", album) })
        } catch (failure: Exception) {
            // Only remove the row created by this operation; preserve the original failure.
            inserted?.let { runCatching { resolver.delete(it, null, null) } }
            photosError("import_failed", failure.message ?: failure.toString(), fields = JSONObject().put("path", path))
        }
    }
}
