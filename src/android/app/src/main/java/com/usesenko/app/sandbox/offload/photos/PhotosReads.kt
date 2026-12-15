package com.usesenko.app.sandbox.offload

import android.content.ContentResolver
import android.database.Cursor
import android.net.Uri
import android.provider.MediaStore
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

internal val photoCollection: Uri get() = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
internal val videoCollection: Uri get() = MediaStore.Video.Media.EXTERNAL_CONTENT_URI
internal fun Cursor.photoLong(column: String): Long = getColumnIndex(column).let { if (it < 0) 0 else getLong(it) }
internal fun Cursor.photoString(column: String): String = getColumnIndex(column).let { if (it < 0) "" else getString(it) ?: "" }

internal class PhotosReads(private val resolver: ContentResolver, private val displayTimeZone: java.util.TimeZone) {
    private fun date(ms: Long, iso: Boolean = false) = photosDate(ms, iso, displayTimeZone)

    fun list(args: OffloadArgs): com.usesenko.app.sandbox.NativeOffloadResult {
        val type = (args.get("type") ?: "all").lowercase()
        if (type !in setOf("photo", "video", "all")) return photosUsage("list: --type must be photo|video|all")
        val clauses = mutableListOf<String>()
        val values = mutableListOf<String>()
        val days = args.getInt("days")
        val start: Long?
        val end: Long?
        if (days != null) {
            val calendar = Calendar.getInstance()
            calendar.set(Calendar.HOUR_OF_DAY, 0); calendar.set(Calendar.MINUTE, 0)
            calendar.set(Calendar.SECOND, 0); calendar.set(Calendar.MILLISECOND, 0)
            calendar.add(Calendar.DAY_OF_YEAR, -(days.takeIf { it > 0 } ?: 7))
            start = calendar.timeInMillis; end = System.currentTimeMillis()
        } else {
            start = parseDate(args.get("start")); end = parseDate(args.get("end"))
        }
        if (start != null) { clauses.add("datetaken >= ?"); values.add(start.toString()) }
        if (end != null) { clauses.add("datetaken <= ?"); values.add(end.toString()) }
        val media = media(type, (args.getInt("limit", "max") ?: 20).coerceIn(1, 100),
            clauses.takeIf { it.isNotEmpty() }?.joinToString(" AND "), values.takeIf { it.isNotEmpty() }?.toTypedArray(), true)
        return photosJson(JSONObject().put("count", media.length()).put("media", media).put("type", type).apply {
            if (start != null) put("range_start", date(start, true))
            if (end != null) put("range_end", date(end, true))
        })
    }

    fun album(args: OffloadArgs): com.usesenko.app.sandbox.NativeOffloadResult {
        val id = args.getLong("id"); val name = args.get("name")
        if (id == null && name == null) return photosUsage("album: --id <bucket_id> or --name <bucket_name> is required")
        val media = media("all", (args.getInt("limit", "max") ?: 50).coerceIn(1, 200),
            if (id != null) "bucket_id = ?" else "bucket_display_name LIKE ?",
            arrayOf(id?.toString() ?: "%$name%"), false)
        return photosJson(JSONObject().put("album", if (id != null) JSONObject().put("id", id) else JSONObject().put("name", name))
            .put("count", media.length()).put("media", media))
    }

    private fun media(type: String, limit: Int, selection: String?, values: Array<String>?, dimensions: Boolean): JSONArray {
        val result = JSONArray()
        val columns = mutableListOf("_id", "_display_name", "datetaken")
        if (dimensions) columns.addAll(listOf("width", "height"))
        columns.addAll(listOf("_size", "mime_type", "bucket_id", "bucket_display_name"))
        for ((kind, uri) in listOf("photo" to photoCollection, "video" to videoCollection)) {
            if (result.length() >= limit || (type != "all" && kind != type)) continue
            resolver.query(uri, columns.toTypedArray(), selection, values, "datetaken DESC")?.use { cursor ->
                while (result.length() < limit && cursor.moveToNext()) {
                    val item = JSONObject().put("id", cursor.photoLong("_id")).put("name", cursor.photoString("_display_name"))
                        .put("media_type", kind).put("size_bytes", cursor.photoLong("_size")).put("mime_type", cursor.photoString("mime_type"))

                    val date = cursor.photoLong("datetaken")
                    if (date > 0) item.put("date", date(date)).put("date_iso", date(date, true))
                    item.put("bucket_id", cursor.photoLong("bucket_id")).put("bucket_name", cursor.photoString("bucket_display_name"))
                    if (dimensions) item.put("width", cursor.photoLong("width")).put("height", cursor.photoLong("height"))
                    result.put(item)
                }
            }
        }
        return result
    }

    fun albums(args: OffloadArgs): com.usesenko.app.sandbox.NativeOffloadResult {
        val type = (args.get("type") ?: "all").lowercase()
        if (type !in setOf("user", "smart", "all")) return photosUsage("albums: --type must be user|smart|all")
        val albums = linkedMapOf<Long, String>()
        if (type != "smart") for (uri in listOf(photoCollection, videoCollection)) {
            resolver.query(uri, arrayOf("bucket_id", "bucket_display_name"), null, null, null)?.use { cursor ->
                while (cursor.moveToNext()) {
                    val id = cursor.photoLong("bucket_id")
                    if (id != 0L && id !in albums) albums[id] = cursor.photoString("bucket_display_name")
                }
            }
        }
        val output = JSONObject().put("albums", JSONArray(albums.map { (id, name) -> JSONObject().put("id", id).put("name", name).put("type", "user") }))
            .put("count", albums.size)
        if (type == "smart") output.put("note", "MediaStore has no smart-album concept on Android. Use --type user or --type all to list buckets.")
        return photosJson(output)
    }

    fun stats(): com.usesenko.app.sandbox.NativeOffloadResult {
        var count = 0; var bytes = 0L; var first = Long.MAX_VALUE; var last = 0L
        resolver.query(photoCollection, arrayOf("datetaken", "_size"), null, null, null)?.use { cursor ->
            while (cursor.moveToNext()) {
                count++; bytes += cursor.photoLong("_size")
                val date = cursor.photoLong("datetaken")
                if (date > 0) { first = minOf(first, date); last = maxOf(last, date) }
            }
        }
        val output = JSONObject().put("total_photos", count).put("total_size_mb", String.format(Locale.US, "%.1f", bytes / 1e6))
        if (last > 0) output.put("earliest", date(first)).put("latest", date(last))
        return photosJson(output)
    }

    private fun parseDate(value: String?): Long? {
        if (value == null) return null
        for (format in listOf("yyyy-MM-dd'T'HH:mm:ssXXX", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd")) {
            runCatching { SimpleDateFormat(format, Locale.US).parse(value)?.time }.getOrNull()?.let { return it }
        }
        return null
    }
}
