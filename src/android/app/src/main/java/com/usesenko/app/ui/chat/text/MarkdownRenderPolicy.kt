package com.usesenko.app.ui.chat.text

import com.usesenko.app.ui.chat.core.StreamFlushPolicy

/**
 * When the markdown renderer parses, where, and what it shows meanwhile. These thresholds hold the line
 * on the main-thread stalls of long replies (ANR traces from Pixel 4a/6 sessions).
 */
internal object MarkdownRenderPolicy {

    /**
     * A live fragment longer than this is shown as a plain-text tail until it finishes. Only giant
     * unsplittable blocks (tables, fences) get here, and re-parsing them on every flush was the ANR load.
     */
    const val LIVE_DEGRADE_CHARS = 8_000
    const val LIVE_TAIL_CHARS = 3_000

    /** Live parses of fragments longer than this are handed to the finished-fragment cache. */
    const val HANDOFF_MIN_CHARS = 2_000

    /** Plain-text preview shown while a finished fragment that missed the cache parses off-main. */
    const val PREVIEW_CHARS = 4_000

    /** How long [com.usesenko.app.ui.chat.StreamingMarkdownText] waits between re-parses while streaming. */
    fun streamingThrottleMs(contentLength: Int): Long = StreamFlushPolicy.intervalMs(contentLength)

    fun degradesLive(raw: String): Boolean = raw.length > LIVE_DEGRADE_CHARS

    fun liveTail(raw: String): String = "…" + raw.takeLast(LIVE_TAIL_CHARS)

    fun handsOffLiveParse(raw: String): Boolean = raw.length > HANDOFF_MIN_CHARS

    fun preview(raw: String): String = raw.take(PREVIEW_CHARS)

    /** Lazy-list key of a document block: the index keeps duplicate blocks (`---`, blank paragraphs) apart. */
    fun documentKey(index: Int, block: MdBlock): String = "$index:${block.raw}"
}

/** Layout rules of markdown tables. */
internal object TableLayout {

    /** Columns of a table: the widest of the header row and the body rows. */
    fun columnCount(headers: List<String>, rows: List<List<String>>): Int = maxOf(headers.size, rows.maxOfOrNull { it.size } ?: 0)

    /** Header row first (when there is one), then the body. */
    fun allRows(headers: List<String>, rows: List<List<String>>): List<List<String>> =
        if (headers.isEmpty()) rows else listOf(headers) + rows

    /**
     * Column cap: five viewport widths (iOS TableColumnCap), so long text stays on one line and scrolls
     * sideways instead of wrapping at one screen width, while staying far below Compose's constraint limit.
     */
    fun maxCellWidth(viewportPx: Int): Int = (viewportPx * 5).coerceAtLeast(1)

    /**
     * Column widths from the cells' intrinsic widths (row-major, [columns] per row, possibly short): the
     * widest capped cell per column; when the table is narrower than the viewport the last column takes
     * the rest.
     */
    fun columnWidths(intrinsic: (Int) -> Int, cellCount: Int, rows: Int, columns: Int, viewportPx: Int): IntArray {
        val cap = maxCellWidth(viewportPx)
        val widths = IntArray(columns)
        for (r in 0 until rows) for (c in 0 until columns) {
            val index = r * columns + c
            if (index < cellCount) widths[c] = maxOf(widths[c], intrinsic(index).coerceIn(0, cap))
        }
        val natural = widths.sum()
        if (natural < viewportPx && columns > 0) widths[columns - 1] += viewportPx - natural
        return widths
    }

    /** Key of a table's horizontal scroll position: stable while rows stream in below the header. */
    fun scrollKey(messageId: String, shardId: String, headers: List<String>): String =
        "$messageId/$shardId/tbl:${headers.joinToString("|")}"
}

/** Media links in markdown: names, durations and where their files may live. */
internal object MarkdownMedia {

    /** File name of a media url: its decoded last segment (a `#` is part of the name, a `?` query is not). */
    fun fileName(url: String): String {
        val last = url.substringBefore('?').substringAfterLast('/')
        return try {
            java.net.URLDecoder.decode(last, "UTF-8")
        } catch (_: Throwable) {
            last
        }
    }

    /** m:ss of a playback position. */
    fun duration(ms: Int): String {
        if (ms <= 0) return "0:00"
        val seconds = ms / 1000
        return "%d:%02d".format(seconds / 60, seconds % 60)
    }

    /** A `senko://` path, decoded: `attachments/x.mp4`. Null for other schemes. */
    fun senkoPath(url: String): String? {
        val stripped = url.substringBefore('?')
        if (!stripped.startsWith("senko://")) return null
        return java.net.URLDecoder.decode(stripped.removePrefix("senko://"), "UTF-8")
    }

    /** The sandbox path a `senko://` path maps to. */
    fun sandboxPath(senkoPath: String): String = "/var/senko/$senkoPath"

    /** The (bucket, file name) to look for in every session when the sandbox lookup misses; attachments by default. */
    fun fallbackParts(senkoPath: String): Pair<String, String> =
        (senkoPath.substringBefore('/', missingDelimiterValue = "").ifEmpty { "attachments" }) to senkoPath.substringAfterLast('/')
}
