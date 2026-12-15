package com.usesenko.app.code.core

/**
 * A running server's completion list for one tab, and the rules both apps share (src/shared/code/completion-cases.json:
 * filtering and order, what an accept applies, which typing keeps a list showing, the prefix before the caret). Pure: the
 * workspace asks, shows and applies (ui/CodeIntelligence.kt). An accept applies only at the revision the list was made
 * for, only through the range and text the engine handed over (its range on the caret's line, holding the caret; else the
 * identifier before the caret), with the item's auto-import edits in the same SE_EDIT (one undo step). The item's command
 * never runs: the engine keeps it. iOS twin: Code/Core/CodeCompletionModel.swift.
 */
class CodeCompletionModel(
    val items: List<CodeCompletionItem> = emptyList(),
    /** The buffer revision the list was made for: only an accept at that revision applies anything. */
    val requestedAt: Long = 0,
    /** The identifier before the caret when the list was asked for. */
    val prefix: String = "",
) {
    override fun toString(): String = "CodeCompletionModel(${items.size}, $requestedAt)"

    fun update(items: List<CodeCompletionItem>, requestedAt: Long, prefix: String) = CodeCompletionModel(items, requestedAt, prefix)

    // Filter and order

    /** Each item's filter key (filterText, else label), and folded (ASCII letters lower case): made once per list. */
    private val keys: Array<String> = Array(items.size) { items[it].filterText ?: items[it].label }
    private val foldedKeys: Array<String> by lazy { Array(keys.size) { fold(keys[it]) } }

    /**
     * Each item's place by sortText (else label), UTF-16 order, then the server's order: made once per list (off the
     * main thread when the list is built there), so a refilter while the person types sorts plain integers.
     */
    private val rank: IntArray by lazy {
        val order = (0 until items.size).sortedWith(compareBy<Int> { items[it].sortText ?: items[it].label }.thenBy { it })
        IntArray(items.size).also { r -> order.forEachIndexed { place, index -> r[index] = place } }
    }

    /** The item at each rank. */
    private val byRank: IntArray by lazy { IntArray(items.size).also { r -> for (index in items.indices) r[rank[index]] = index } }

    /** Computes the per-list tables now (call it off the main thread, where the list is read). */
    fun prepared(): CodeCompletionModel = also { foldedKeys; byRank }

    /**
     * The items [prefix] keeps, in order: by tier (the filter key starts with the prefix as typed; starts with it ignoring
     * ASCII case; holds its characters in order, ASCII case ignored), then by sortText (else label) in UTF-16 order, then
     * the server's order. The filter key is filterText, else label.
     */
    fun filtered(prefix: String): List<CodeCompletionItem> {
        val folded = fold(prefix)
        val n = items.size
        val order = LongArray(n)
        var count = 0
        for (index in 0 until n) {
            val tier = tier(keys[index], foldedKeys[index], prefix, folded) ?: continue
            // String.compareTo's UTF-16 order is in rank; tier first, then rank (which ends in the server's order).
            order[count++] = tier.toLong() * n + rank[index]
        }
        java.util.Arrays.sort(order, 0, count)
        return List(count) { items[byRank[(order[it] % n).toInt()]] }
    }

    companion object {
        private fun tier(key: String, keyFolded: String, typed: String, folded: String): Int? {
            if (typed.isEmpty()) return 0
            if (key.startsWith(typed)) return 0
            if (keyFolded.startsWith(folded)) return 1
            var next = 0
            for (unit in keyFolded) if (next < folded.length && unit == folded[next]) next += 1
            return if (next == folded.length) 2 else null
        }

        /** ASCII letters fold to lower case; every other code unit compares as it is. */
        private fun fold(text: String): String {
            val out = CharArray(text.length)
            for (i in text.indices) {
                val c = text[i]
                out[i] = if (c in 'A'..'Z') c + 0x20 else c
            }
            return String(out)
        }

        // Accept

        /**
         * What accepting [item] applies, as one SE_EDIT in the current text's coordinates (sorted by position), or null
         * when nothing may be applied: the list was made for another revision ([listRevision]), or the item's range is not
         * on the caret's line, doesn't hold the caret, or ends past the line ([line], the caret's line now). With no range
         * the item replaces the identifier before the caret.
         */
        fun edits(item: CodeCompletionItem, caret: CodePos, revision: Long, listRevision: Long, line: String): List<CodeTextEdit>? {
            if (revision != listRevision) return null
            val length = line.length
            if (caret.col > length) return null
            val start: CodePos
            val end: CodePos
            val range = item.range
            if (range != null) {
                if (range.start.line != caret.line || range.end.line != caret.line || range.start.col > caret.col ||
                    caret.col > range.end.col || range.end.col > length) return null
                start = range.start
                end = range.end
            } else {
                start = CodePos(caret.line, prefix(line, caret.col).first)
                end = caret
            }
            val edits = item.additional.map { it.edit }.toMutableList()
            edits += CodeTextEdit(start, end, item.insert)
            edits.sortWith(compareBy<CodeTextEdit> { it.start }.thenBy { it.end })
            return edits
        }

        /**
         * Where the selection goes after [edits] (what [edits] gave for [item]) applied: the item's `select` range, counted
         * from where `insert` landed, else a caret at the end of `insert`.
         */
        fun selection(item: CodeCompletionItem, edits: List<CodeTextEdit>): CodeSel? {
            val extra = item.additional.map { it.edit }.toSet()
            val main = edits.firstOrNull { it !in extra } ?: return null
            val landing = shifted(main.start, edits.filter { it != main && it.end <= main.start })
            val units = item.insert
            fun position(offset: Int) = advance(landing, units, offset.coerceIn(0, units.length))
            val select = item.select
            if (select != null) return CodeSel(position(minOf(select.first, select.second)), position(maxOf(select.first, select.second)))
            return CodeSel.caret(position(units.length))
        }

        /** [pos] (in the text before [edits], each ending at or before it) in the text after them. */
        private fun shifted(pos: CodePos, edits: List<CodeTextEdit>): CodePos {
            var lineShift = 0
            var shiftLine: Int? = null
            var colShift = 0
            for (edit in edits.sortedWith(compareBy<CodeTextEdit> { it.start }.thenBy { it.end })) {
                val start = CodePos(edit.start.line + lineShift, edit.start.col + if (edit.start.line == shiftLine) colShift else 0)
                val end = advance(start, edit.text, edit.text.length)
                lineShift = end.line - edit.end.line
                colShift = end.col - edit.end.col
                shiftLine = edit.end.line
            }
            return CodePos(pos.line + lineShift, pos.col + if (pos.line == shiftLine) colShift else 0)
        }

        /** The position after the first [count] UTF-16 units of [text] inserted at [from]: `\n` (or `\r\n`) starts a line. */
        private fun advance(from: CodePos, text: String, count: Int): CodePos {
            var line = from.line
            var col = from.col
            var index = 0
            while (index < count) {
                val unit = text[index]
                if (unit == '\n' || (unit == '\r' && index + 1 < count && text[index + 1] == '\n')) {
                    if (unit == '\r') index += 1
                    line += 1
                    col = 0
                } else {
                    col += 1
                }
                index += 1
            }
            return CodePos(line, col)
        }

        // Typing

        /**
         * Whether a list still shows (filtered by the longer prefix, never accepted until asked again for the new revision)
         * after the person typed [text] at the caret: only identifier characters keep it.
         */
        fun keeps(text: String): Boolean = isIdentifier(text)

        /** Whether [text] is made only of identifier characters (letters, digits, `_`; Unicode letters count). */
        fun isIdentifier(text: String): Boolean =
            text.isNotEmpty() && text.codePoints().allMatch { it == '_'.code || Character.isLetter(it) || Character.isDigit(it) ||
                Character.getType(it) == Character.LETTER_NUMBER.toInt() || Character.getType(it) == Character.OTHER_NUMBER.toInt() }

        /** The identifier (letters, digits, `_`) before UTF-16 column [col] of [line]: where it starts and its text. */
        fun prefix(line: String, col: Int): Pair<Int, String> {
            val end = minOf(col, line.length).coerceAtLeast(0)
            var start = end
            while (start > 0) {
                // One character back (a surrogate pair is one).
                var from = start - 1
                if (from > 0 && Character.isLowSurrogate(line[from]) && Character.isHighSurrogate(line[from - 1])) from -= 1
                if (!isIdentifier(line.substring(from, start))) break
                start = from
            }
            return start to line.substring(start, end)
        }
    }
}
