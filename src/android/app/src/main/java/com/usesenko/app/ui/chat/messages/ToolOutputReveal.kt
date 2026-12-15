package com.usesenko.app.ui.chat.messages

/**
 * Long tool output in the sheet is revealed a window at a time, so opening a
 * 70 KB result composes a few hundred lines instead of all of it (iOS
 * ToolLiveSheet lazy reveal). The text is cut into [LINES_PER_CHUNK]-line
 * chunks; the window grows by [CHUNKS_PER_STEP] when the reader nears the end
 * or taps "Load more", and to everything on "Load all".
 */
internal class ToolOutputReveal private constructor(val chunks: List<String>) {

    val total: Int get() = chunks.size

    /** The first window: up to [INITIAL_CHUNKS], fewer once it reaches [INITIAL_BYTES] (at least one). */
    val initial: Int get() {
        if (chunks.isEmpty()) return 0
        var bytes = 0
        var taken = 0
        for (chunk in chunks) {
            if (taken == INITIAL_CHUNKS) break
            taken++
            bytes += chunk.toByteArray(Charsets.UTF_8).size
            if (bytes >= INITIAL_BYTES) break
        }
        return taken
    }

    /** The text of the first [revealed] chunks (always at least one). */
    fun shown(revealed: Int): String =
        chunks.take(revealed.coerceIn(1, maxOf(total, 1))).joinToString("\n")

    /** The window for a text that may have outgrown [revealed]: never less than its first window. */
    fun window(revealed: Int, firstWindow: Int = initial): Int = maxOf(revealed, firstWindow)

    /** The window after one more step. */
    fun next(revealed: Int): Int = (revealed + CHUNKS_PER_STEP).coerceAtMost(total)

    fun hasMore(revealed: Int): Boolean = revealed < total

    /** Lines "Load more" adds: a whole step, or what is left. */
    fun moreLines(revealed: Int): Int = minOf(CHUNKS_PER_STEP, total - revealed) * LINES_PER_CHUNK

    /** Lines still hidden, as "Load all (~N)" counts them (in whole chunks). */
    fun remainingLines(revealed: Int): Int = (total - revealed) * LINES_PER_CHUNK

    companion object {
        const val LINES_PER_CHUNK = 40
        const val INITIAL_CHUNKS = 5
        const val CHUNKS_PER_STEP = 5
        const val INITIAL_BYTES = 10 * 1024

        /** How close (px) to the end of what is shown the reader must scroll to grow it. */
        const val GROW_WITHIN_PX = 600

        fun of(text: String): ToolOutputReveal =
            ToolOutputReveal(if (text.isEmpty()) emptyList() else text.split("\n").chunked(LINES_PER_CHUNK) { it.joinToString("\n") })

        /** True once the scroll position is within [GROW_WITHIN_PX] of a known, finite end. */
        fun nearEnd(scroll: Int, maxScroll: Int): Boolean =
            maxScroll > 0 && maxScroll != Int.MAX_VALUE && scroll >= maxScroll - GROW_WITHIN_PX
    }
}

/**
 * Tells a text that grew from one that was replaced. A live tool's output changes on every tick
 * and must keep the reader's window; only different text starts again from the first window.
 */
internal class RevealGeneration {
    private var text: String? = null
    private var generation = 0

    /** Unchanged while each [next] extends the one before. */
    fun of(next: String): Int {
        val before = text
        if (before != null && !next.startsWith(before)) generation++
        text = next
        return generation
    }
}
