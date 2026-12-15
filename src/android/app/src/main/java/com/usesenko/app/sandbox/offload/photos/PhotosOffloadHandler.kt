package com.usesenko.app.sandbox.offload

import android.content.Context
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class PhotosOffloadHandler(private val context: Context) : NativeOffloadHandler {
    private val displayTimeZone = java.util.TimeZone.getDefault()

    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val args = OffloadArgs(request.argv.drop(1), setOf("confirm", "help", "h") + OffloadOutput.OUTPUT_FLAGS)
        // Help that was asked for is not an error, with or without a command word.
        if (args.hasFlag("help", "h")) return NativeOffloadResult(0, PHOTOS_HELP)
        val command = args.positional.firstOrNull() ?: return NativeOffloadResult(2, PHOTOS_HELP)
        val result = try {
            OffloadGate.enforce("photos", "android-photos", args, request)?.let { return it }
            val access = PhotosAccess(context)
            access.requireMedia()?.let { return it }
            val reads = PhotosReads(context.contentResolver, displayTimeZone)
            val writes = PhotosWrites(context.contentResolver)
            when (command) {
                "list" -> reads.list(args)
                "stats" -> reads.stats()
                "albums" -> reads.albums(args)
                "album" -> reads.album(args)
                "near" -> PhotosNear(context.contentResolver, access, displayTimeZone).find(args)
                "create-album" -> writes.createAlbum(args)
                "favorite" -> writes.favorite(args)
                "delete" -> writes.delete(args)
                "import", "save" -> writes.importFile(args, request)
                "export" -> PhotosExport(context).export(args, request)
                else -> NativeOffloadResult(2, "android-photos: unknown subcommand '$command'\n$PHOTOS_HELP")
            }
        } catch (failure: SecurityException) {
            photosError("mediastore_blocked", "Media access refused by the system. READ_MEDIA_IMAGES (or partial READ_MEDIA_VISUAL_USER_SELECTED on A14+) not granted. Ask the user to grant Photos/Media permission in Android settings.. Underlying: ${failure.message}", 77)
        } catch (failure: Exception) {
            photosError("mediastore_error", failure.message ?: failure.toString())
        }
        return result.copy(output = OffloadOutput.formatBody(result.output.trimEnd('\n'), args) + "\n")
    }
}

internal fun photosJson(value: Any) = NativeOffloadResult(0, when (value) {
    is JSONObject -> value.toString(2)
    is JSONArray -> value.toString(2)
    else -> value.toString()
} + "\n")
internal fun photosError(code: String, message: String, exit: Int = 1, fields: JSONObject = JSONObject()) =
    NativeOffloadResult(exit, fields.put("error", code).put("message", message).toString() + "\n")
internal fun photosUsage(message: String) = NativeOffloadResult(2, "android-photos $message\n")
internal fun photosDate(ms: Long, iso: Boolean, displayTimeZone: java.util.TimeZone): String =
    SimpleDateFormat(if (iso) "yyyy-MM-dd'T'HH:mm:ssXXX" else "yyyy-MM-dd HH:mm:ss", Locale.US).apply { if (!iso) timeZone = displayTimeZone }.format(Date(ms))
