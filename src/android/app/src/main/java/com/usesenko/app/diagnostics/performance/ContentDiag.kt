package com.usesenko.app.diagnostics

import java.util.concurrent.atomic.AtomicReference

const val CONTENT_DIAG_MIN_CHARS = 5_000

/** Cheap text-shape diagnostics; these counts do not attempt to render Markdown. */
object ContentDiag {
    data class Summary(val chars: Int, val lines: Int, val paragraphs: Int, val tableCount: Int, val codeBlockCount: Int, val mathCount: Int) {
        val hasTable get() = tableCount > 0
        val hasCodeBlock get() = codeBlockCount > 0
        val hasMath get() = mathCount > 0
        fun asLogFields() = "chars=$chars lines=$lines paragraphs=$paragraphs hasTable=$hasTable tableCount=$tableCount hasCodeBlock=$hasCodeBlock codeBlockCount=$codeBlockCount hasMath=$hasMath mathCount=$mathCount"
    }
    private val paragraphBreak = Regex("\\n\\s*\\n")
    private val fenceStart = Regex("(?m)^\\s{0,3}(?:`{3}|~{3})")
    private val tableCell = Regex(":?-{2,}:?")

    fun summarize(text: String): Summary {
        if (text.isEmpty()) return Summary(0, 0, 0, 0, 0, 0)
        val fences = fenceStart.findAll(text).count()
        var tables = 0
        for (line in text.splitToSequence('\n')) {
            val trimmed = line.trim()
            var cells = 0
            val allCells = trimmed.removePrefix("|").removeSuffix("|").splitToSequence('|').all { cells++; tableCell.matches(it.trim()) }
            if (allCells && cells >= 2) tables++
        }
        fun occurrences(token: String): Int {
            var count = 0
            var next = text.indexOf(token)
            while (next >= 0) { count++; next = text.indexOf(token, next + token.length) }
            return count
        }
        return Summary(text.length, text.count { it == '\n' } + 1,
            paragraphBreak.findAll(text.trim()).count() + 1, tables, (fences + 1) / 2,
            occurrences("\$\$") / 2 + occurrences("\\(") + occurrences("\\["))
    }

    data class RenderMarker(val sessionId: String, val messageId: String, val summary: Summary)
    private val current = AtomicReference<RenderMarker?>()
    fun setCurrentRender(sessionId: String, messageId: String, summary: Summary) {
        current.set(RenderMarker(sessionId, messageId, summary))
    }
    fun clearCurrentRender(messageId: String) {
        while (true) {
            val marker = current.get() ?: return
            if (marker.messageId != messageId || current.compareAndSet(marker, null)) return
        }
    }
    fun currentRenderLogFields(): String = current.get()?.let {
        " renderSession=${it.sessionId} renderMsg=${it.messageId} ${it.summary.asLogFields()}"
    }.orEmpty()
}
