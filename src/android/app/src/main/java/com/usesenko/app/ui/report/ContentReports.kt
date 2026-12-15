package com.usesenko.app.ui.report

import android.content.Context
import android.graphics.Bitmap
import android.util.Base64
import com.usesenko.app.BuildConfig
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.ui.components.loadBitmap
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import kotlin.math.max

/** Something AI-generated the person wants to flag: a reply's text, or an image. */
data class ContentReportDraft(val kind: Kind, val content: String = "", val image: Any? = null, val model: String = "") {
    enum class Kind(val wire: String) { TEXT("text"), IMAGE("image") }
}

/** Why it is being reported; [wire] is the backend's reason code. */
enum class ReportReason(val wire: String) {
    OFFENSIVE("offensive"), SEXUAL("sexual"), VIOLENT("violent"), HARASSMENT("harassment"), MISLEADING("misleading"), OTHER("other"),
}

/**
 * Google Play's AI-Generated Content policy: people can flag offensive output without leaving the app.
 * Reports go to the Senko backend (`POST /v1/reports`) for the owner to review.
 */
object ContentReports {
    const val MAX_CONTENT = 8000
    const val MAX_NOTE = 1000
    private const val MAX_IMAGE_BYTES = 300_000
    private const val IMAGE_EDGE = 640

    /** The request body. Pure apart from the image encode, so it is testable. */
    fun body(draft: ContentReportDraft, reason: ReportReason, note: String, imageJpeg: ByteArray?): String = JSONObject().apply {
        put("kind", draft.kind.wire)
        put("reason", reason.wire)
        put("note", note.trim().take(MAX_NOTE))
        put("content", draft.content.take(MAX_CONTENT))
        if (imageJpeg != null && draft.kind == ContentReportDraft.Kind.IMAGE) put("image", Base64.encodeToString(imageJpeg, Base64.NO_WRAP))
        put("model", draft.model.take(200))
        put("platform", "android")
        put("app_version", BuildConfig.VERSION_NAME.take(40))
    }.toString()

    suspend fun send(context: Context, draft: ContentReportDraft, reason: ReportReason, note: String) {
        val jpeg = draft.image?.let { loadBitmap(context, it) }?.let(::thumbnail)
        SenkoApiClient.get(context).report(body(draft, reason, note, jpeg))
    }

    /** A small JPEG under the backend's cap: enough to see what was reported. */
    internal fun thumbnail(bitmap: Bitmap): ByteArray? {
        val scale = IMAGE_EDGE.toFloat() / max(bitmap.width, bitmap.height)
        val small = if (scale < 1f) Bitmap.createScaledBitmap(bitmap, (bitmap.width * scale).toInt().coerceAtLeast(1), (bitmap.height * scale).toInt().coerceAtLeast(1), true) else bitmap
        for (quality in intArrayOf(80, 60, 40)) {
            val bytes = ByteArrayOutputStream().also { small.compress(Bitmap.CompressFormat.JPEG, quality, it) }.toByteArray()
            if (bytes.size <= MAX_IMAGE_BYTES) return bytes
        }
        return null
    }
}
