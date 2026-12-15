package com.usesenko.app.ui.preview

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.net.Uri
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.AddToHomeScreen
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import com.usesenko.app.MainActivity
import com.usesenko.app.R
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.sandbox.GuestPaths
import com.usesenko.app.ui.components.SenkoPassingNoteState
import java.text.BreakIterator
import java.util.Locale

/** Pins a sandbox HTML preview to the launcher as a shortcut into its chat. */
object WebPreviewShortcut {
    private const val TAG = "WebPreviewShortcut"
    private const val SHORT_LABEL_LIMIT = 20
    private const val LONG_LABEL_LIMIT = 40

    /** [notes]: the preview's passing notes, for "requested" and "not supported". */
    fun pin(context: Context, notes: SenkoPassingNoteState, sessionId: String, url: String, title: String, favicon: Bitmap?) {
        if (!url.startsWith("file://") || sessionId.isBlank()) {
            AppLogger.warning(TAG, "Refused to pin ${com.usesenko.app.util.SecretRedaction.address(url).take(80)}")
            return
        }
        if (!ShortcutManagerCompat.isRequestPinShortcutSupported(context)) {
            notes.show(context.getString(R.string.webpreview_pin_to_home_unsupported), Icons.Outlined.ErrorOutline)
            return
        }
        val path = Uri.parse(url).path
        if (path.isNullOrEmpty()) {
            AppLogger.warning(TAG, "Pinned preview has no path")
            return
        }
        val resourcePath = PreviewShortcutRules.resourcePath(path)
        val id = PreviewShortcutRules.shortcutId(sessionId, resourcePath)
        val label = PreviewShortcutRules.label(title, resourcePath, context.getString(R.string.webpreview_shortcut_default_label))
        val shortcut = ShortcutInfoCompat.Builder(context, id)
            .setShortLabel(PreviewShortcutRules.truncated(label, SHORT_LABEL_LIMIT))
            .setLongLabel(PreviewShortcutRules.truncated(label, LONG_LABEL_LIMIT))
            .setIcon(IconCompat.createWithBitmap(favicon ?: MonogramIcon.render(label, id)))
            .setIntent(previewIntent(context, sessionId, resourcePath, title))
            .build()
        val requested = ShortcutManagerCompat.requestPinShortcut(context, shortcut, null)
        AppLogger.info(TAG, "Pin request for $id: $requested")
        if (requested) notes.show(context.getString(R.string.webpreview_pin_to_home_requested), Icons.AutoMirrored.Outlined.AddToHomeScreen)
    }

    private fun previewIntent(context: Context, sessionId: String, resourcePath: String, title: String) =
        Intent(Intent.ACTION_VIEW, previewLink(sessionId, resourcePath, title), context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)

    /** `DeepLinkHandler` reads this back as `OpenHtmlPreview`. */
    internal fun previewLink(sessionId: String, resourcePath: String, title: String): Uri =
        Uri.Builder().scheme("senko").authority("session")
            .path(PreviewShortcutRules.linkPath(sessionId, resourcePath))
            .appendQueryParameter("title", title)
            .build()

}

/** Android-free rules for the shortcut. The id is stable so that a re-pin replaces the old one. */
internal object PreviewShortcutRules {
    fun resourcePath(path: String): String {
        val inRoot = GuestPaths.normalize(path).removePrefix(GuestPaths.ROOT)
        return if (inRoot.startsWith("/")) inRoot else "/$inRoot"
    }

    fun shortcutId(sessionId: String, resourcePath: String): String =
        "html_preview_" + Integer.toHexString((sessionId + resourcePath).hashCode())

    fun linkPath(sessionId: String, resourcePath: String): String = "/$sessionId$resourcePath"

    fun label(title: String, resourcePath: String, fallback: String): String =
        title.ifBlank { resourcePath.substringAfterLast('/').substringBeforeLast('.').ifBlank { fallback } }

    /** At most [limit] UTF-16 units, ending on a grapheme boundary. A first grapheme longer than that stays whole. */
    fun truncated(text: String, limit: Int): String {
        if (text.length <= limit) return text
        val graphemes = BreakIterator.getCharacterInstance().apply { setText(text) }
        val end = if (graphemes.isBoundary(limit)) limit else graphemes.preceding(limit)
        return text.substring(0, if (end > 0) end else graphemes.following(0))
    }

    data class Monogram(val glyph: String, val isEmoji: Boolean)

    fun monogram(label: String): Monogram {
        val text = label.substring(visibleStart(label))
        if (text.isEmpty()) return Monogram("S", isEmoji = false)
        val grapheme = firstGrapheme(text)
        return if (isEmoji(grapheme)) Monogram(grapheme, isEmoji = true)
        else Monogram(firstGrapheme(grapheme.uppercase(Locale.ROOT)), isEmoji = false)
    }

    private fun firstGrapheme(text: String): String {
        val graphemes = BreakIterator.getCharacterInstance().apply { setText(text) }
        return text.substring(0, graphemes.following(0))
    }

    private fun visibleStart(text: String): Int {
        var index = 0
        while (index < text.length) {
            val codePoint = text.codePointAt(index)
            if (!drawsNothing(codePoint)) break
            index += Character.charCount(codePoint)
        }
        return index
    }

    private fun drawsNothing(codePoint: Int): Boolean {
        val type = Character.getType(codePoint)
        return Character.isWhitespace(codePoint) || Character.isSpaceChar(codePoint) || Character.isISOControl(codePoint) ||
            type == Character.FORMAT.toInt() || type == Character.NON_SPACING_MARK.toInt()
    }

    private fun isEmoji(grapheme: String): Boolean = grapheme.codePoints().anyMatch {
        Character.getType(it) == Character.OTHER_SYMBOL.toInt() || it in EMOJI_JOINERS
    }

    private val EMOJI_JOINERS = setOf(0x200D, 0xFE0F, 0x20E3)

    /** Warm tones from the approved palette, each at least 4.5:1 under white. */
    val monogramColors = intArrayOf(
        0xFFAA421D.toInt(), 0xFF8A4B1F.toInt(), 0xFF7B3F3A.toInt(), 0xFF775E4B.toInt(),
        0xFF62674C.toInt(), 0xFF5E4A3A.toInt(), 0xFF8F5B1A.toInt(), 0xFF8C4A55.toInt(),
    )

    fun monogramColor(seed: String): Int = monogramColors[seed.hashCode().mod(monogramColors.size)]
}

private object MonogramIcon {
    private const val SIZE_PX = 192
    private const val LETTER_SCALE = 0.5f
    private const val EMOJI_SCALE = 0.58f

    fun render(label: String, seed: String): Bitmap {
        val center = SIZE_PX / 2f
        val (glyph, isEmoji) = PreviewShortcutRules.monogram(label)
        val bitmap = Bitmap.createBitmap(SIZE_PX, SIZE_PX, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val disc = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = PreviewShortcutRules.monogramColor(seed) }
        canvas.drawCircle(center, center, center, disc)
        val text = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textAlign = Paint.Align.CENTER
            textSize = SIZE_PX * if (isEmoji) EMOJI_SCALE else LETTER_SCALE
            if (!isEmoji) typeface = Typeface.DEFAULT_BOLD
        }
        canvas.drawText(glyph, center, center - (text.ascent() + text.descent()) / 2f, text)
        return bitmap
    }
}
