package com.usesenko.app.images.ui

import com.usesenko.app.R
import com.usesenko.app.ui.editor.EditorHeaderItem
import com.usesenko.app.ui.editor.EditorHeaderRules

/** The Photos header's items: the editor kit's [EditorHeaderItem]. */
typealias ImagesHeaderItem = EditorHeaderItem

/**
 * The Photos editor's header rules, pure so they are unit-tested. Twin of iOS `ImagesChrome`. The rules themselves live in
 * the editor kit ([EditorHeaderRules], shared with Videos); Photos' bar holds five items: Undo, Redo, Ask Senko, Share, ⋯.
 */
object ImagesChrome {
    /** The editor's side margins (each side). */
    const val HEADER_MARGIN_DP = EditorHeaderRules.MARGIN_DP
    /** One trailing button (and Done's checkmark-only button): a 48dp target. */
    const val HEADER_SLOT_DP = EditorHeaderRules.SLOT_DP
    /** The least room kept between Done and the trailing buttons. */
    const val HEADER_GAP_DP = EditorHeaderRules.GAP_DP
    /** Done's TextButton beyond its label: the padding, the checkmark and the space after it. */
    const val DONE_CHROME_DP = EditorHeaderRules.DONE_CHROME_DP
    /** A Material TextButton is at least this wide. */
    const val DONE_MIN_DP = EditorHeaderRules.DONE_MIN_DP
    /** Photos' full bar. */
    val allItems = listOf(ImagesHeaderItem.UNDO, ImagesHeaderItem.REDO, ImagesHeaderItem.ASK, ImagesHeaderItem.SHARE, ImagesHeaderItem.MORE)
    /** Narrower than this, Redo moves into the `⋯` menu: Done's checkmark, the gap and five items need it (320). */
    val REDO_MIN_WIDTH_DP = EditorHeaderRules.redoMinWidthDp(allItems.size)
    val shareFormats = listOf("png", "jpg", "webp", "tiff", "psd")

    fun headerItems(widthDp: Int): List<ImagesHeaderItem> = EditorHeaderRules.items(allItems, widthDp)

    /** The trailing buttons' width for these items. */
    fun trailingWidth(items: List<ImagesHeaderItem>): Int = EditorHeaderRules.trailingWidth(items.size)

    /** The labelled Done's width for a label [labelDp] wide. */
    fun doneWidth(labelDp: Float): Float = EditorHeaderRules.doneWidth(labelDp)

    /**
     * Whether Done shows its label at [widthDp] (the editor pane's width): margins + labelled Done + gap + the trailing
     * buttons fit. [labelDp]: the localized "Done" measured in the button's font (the screen measures it).
     */
    fun doneShowsLabel(widthDp: Int, labelDp: Float): Boolean = EditorHeaderRules.doneShowsLabel(widthDp, labelDp, allItems.size)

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
