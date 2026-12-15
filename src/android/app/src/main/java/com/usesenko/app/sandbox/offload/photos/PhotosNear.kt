package com.usesenko.app.sandbox.offload

import android.content.ContentResolver
import android.content.ContentUris
import android.provider.MediaStore
import androidx.exifinterface.media.ExifInterface
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale
import kotlin.math.*

internal class PhotosNear(private val resolver: ContentResolver, private val access: PhotosAccess, private val displayTimeZone: java.util.TimeZone) {
    fun find(args: OffloadArgs): NativeOffloadResult {
        val latitude = args.getDouble("lat") ?: args.positional.getOrNull(1)?.toDoubleOrNull()
        val longitude = args.getDouble("lon", "lng") ?: args.positional.getOrNull(2)?.toDoubleOrNull()
        if (latitude == null || longitude == null) return photosUsage("near: --lat <lat> --lon <lon> required (positional <lat> <lon> also accepted)")
        val radius = args.getDouble("radius") ?: 1.0
        val limit = (args.getInt("limit", "max") ?: 20).coerceIn(1, 100)
        access.requireLocation()?.let { return it }
        val original = access.originalLocation()
        val matches = JSONArray()
        // Every photo is opened for its EXIF, so only the newest are scanned.
        var scanned = 0
        resolver.query(photoCollection, arrayOf("_id", "_display_name", "datetaken"), null, null, "datetaken DESC")?.use { cursor ->
            while (matches.length() < limit && scanned < SCAN_LIMIT && cursor.moveToNext()) {
                scanned++
                val id = cursor.photoLong("_id")
                val coordinates = runCatching {
                    val uri = ContentUris.withAppendedId(photoCollection, id).let { if (original) MediaStore.setRequireOriginal(it) else it }
                    resolver.openInputStream(uri)?.use { stream -> FloatArray(2).takeIf { ExifInterface(stream).getLatLong(it) } }
                }.getOrNull() ?: continue
                val lat = coordinates[0].toDouble(); val lon = coordinates[1].toDouble()
                val dLat = Math.toRadians(lat - latitude); val dLon = Math.toRadians(lon - longitude)
                val a = sin(dLat / 2).pow(2) + cos(Math.toRadians(latitude)) * cos(Math.toRadians(lat)) * sin(dLon / 2).pow(2)
                val distance = 6371.0 * 2 * atan2(sqrt(a), sqrt(1 - a))
                if (distance <= radius) matches.put(JSONObject().put("id", id).put("name", cursor.photoString("_display_name"))
                    .apply { val date = cursor.photoLong("datetaken"); if (date > 0) put("date", photosDate(date, false, displayTimeZone)) }.put("latitude", lat).put("longitude", lon)
                    .put("distance_km", String.format(Locale.US, "%.2f", distance)))
            }
        }
        val note = if (android.os.Build.VERSION.SDK_INT >= 29 && !original) "  (GPS EXIF is redacted without the ACCESS_MEDIA_LOCATION permission; add it to AndroidManifest and request it from the user.)"
            else if (scanned == SCAN_LIMIT) "  (scanned the newest $SCAN_LIMIT photos; no matches in that window)" else ""
        return if (matches.length() > 0) photosJson(matches) else NativeOffloadResult(0, "No photos found within ${radius}km of ($latitude, $longitude).$note\n")
    }

    private companion object { const val SCAN_LIMIT = 500 }
}
