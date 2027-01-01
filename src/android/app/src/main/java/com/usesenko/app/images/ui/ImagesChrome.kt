package com.usesenko.app.images.ui

import com.usesenko.app.R
import com.usesenko.app.ui.editor.EditorHeaderRules

/** The Photos editor's small rules, pure so they are unit-tested. Twin of iOS `ImagesChrome`. */
object ImagesChrome {
    /** What Share sends. */
    const val SHARE_FORMAT = "png"
    val exportFormats = listOf("png", "jpg", "webp", "tiff", "psd")

    /** String resource for `Saved`, `Editing…` or `Not saved`. */
    fun saveState(busy: Boolean, saved: Boolean, failed: Boolean): Int = EditorHeaderRules.saveState(busy, saved, failed)

    /** The trimmed title, or null when nothing is left to name the image. Uncut, as before (the field caps typing at 80). */
    fun validTitle(raw: String): String? = EditorHeaderRules.validTitle(raw, limit = null)
}

/**
 * The Image Size dialog's typed values, an immutable value so Compose state sees every change.
 * Seeded from the document when the dialog opens and owned by the dialog until Apply, so a model
 * refresh cannot overwrite what the person is typing.
 */
data class ImagesImageSizeDraft(val width: String, val height: String, val locked: Boolean, val aspect: Double) {
    private fun parse(text: String): Int? = text.trim().toIntOrNull()?.takeIf { it in RANGE }

    fun setWidth(text: String): ImagesImageSizeDraft =
        copy(width = text, height = if (locked) parse(text)?.let { Math.round(it / aspect).toInt().toString() } ?: height else height)

    fun setHeight(text: String): ImagesImageSizeDraft =
        copy(height = text, width = if (locked) parse(text)?.let { Math.round(it * aspect).toInt().toString() } ?: width else width)

    fun withLocked(value: Boolean) = copy(locked = value)

    val size: Pair<Int, Int>? get() = parse(width)?.let { w -> parse(height)?.let { h -> w to h } }
    val message: Int? get() = if (size == null) R.string.images_size_range else null

    companion object {
        val RANGE = 1..16384
        /** Saved as plain values, so typed width/height survive the Activity being recreated (rotation, fold). */
        val Saver: androidx.compose.runtime.saveable.Saver<ImagesImageSizeDraft, Any> =
            androidx.compose.runtime.saveable.listSaver<ImagesImageSizeDraft, Any>(
                save = { listOf(it.width, it.height, it.locked, it.aspect) },
                restore = { ImagesImageSizeDraft(it[0] as String, it[1] as String, it[2] as Boolean, it[3] as Double) })
        fun of(width: Int, height: Int) =
            ImagesImageSizeDraft(width.toString(), height.toString(), true, maxOf(1, width).toDouble() / maxOf(1, height))
    }
}
