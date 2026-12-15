package com.usesenko.app.ui.settings

/**
 * The bundled open-source notices (`assets/licenses/senko-core-licenses.txt`, written by
 * src/shared/core/scripts/licenses.py) as the licenses screen shows them: blocks split at blank lines, with the
 * file's section titles (a line underlined with `===`) and each license text's title (`License text <id>` between
 * `---` rules) marked as headings. Search finds the blocks holding the query, ignoring case. No Android types.
 */
object LicenseText {
    data class Block(val text: String, val heading: Boolean = false)

    fun parse(text: String): List<Block> {
        val lines = text.replace("\r\n", "\n").split('\n')
        val out = ArrayList<Block>()
        val paragraph = ArrayList<String>()
        fun flush() {
            // Trailing blank lines inside a paragraph never show.
            while (paragraph.isNotEmpty() && paragraph.last().isBlank()) paragraph.removeAt(paragraph.lastIndex)
            if (paragraph.isNotEmpty()) out += Block(paragraph.joinToString("\n"))
            paragraph.clear()
        }
        var i = 0
        while (i < lines.size) {
            val line = lines[i]
            val next = lines.getOrNull(i + 1)
            when {
                line.isBlank() -> flush()
                // "Fonts" over "=====".
                next != null && isRule(next, '=') && !isRule(line, '=') && line.isNotBlank() -> {
                    flush()
                    out += Block(line.trim(), heading = true)
                    i += 2
                    continue
                }
                // A rule, a title, a rule: "License text 0178e21322b0".
                isRule(line, '-') && next != null && next.isNotBlank() && lines.getOrNull(i + 2)?.let { isRule(it, '-') } == true -> {
                    flush()
                    out += Block(next.trim(), heading = true)
                    i += 3
                    continue
                }
                else -> paragraph += line
            }
            i++
        }
        flush()
        return out
    }

    /** A line of at least three [char]s and nothing else. */
    private fun isRule(line: String, char: Char): Boolean {
        val t = line.trim()
        return t.length >= 3 && t.all { it == char }
    }

    /** The indices of the blocks holding [query] (ignoring case); none for a blank query. */
    fun matches(blocks: List<Block>, query: String): List<Int> {
        val q = query.trim()
        if (q.isEmpty()) return emptyList()
        return blocks.indices.filter { blocks[it].text.contains(q, ignoreCase = true) }
    }

    /** Where [query] occurs in [text] (ignoring case), as ranges; none for a blank query. */
    fun ranges(text: String, query: String): List<IntRange> {
        val q = query.trim()
        if (q.isEmpty()) return emptyList()
        val out = ArrayList<IntRange>()
        var at = text.indexOf(q, ignoreCase = true)
        while (at >= 0) {
            out += at until at + q.length
            at = text.indexOf(q, at + q.length, ignoreCase = true)
        }
        return out
    }
}
