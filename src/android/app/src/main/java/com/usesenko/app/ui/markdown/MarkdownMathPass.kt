package com.usesenko.app.ui.markdown

import com.usesenko.app.ui.markdown.MarkdownParser.Block
import com.usesenko.app.ui.markdown.MarkdownParser.MathSpan

/** Extract formulas before block parsing, then restore display formulas into the AST. */
internal object MarkdownMathPass {
    private const val marker = '\uFFFC'
    private val placeholder = Regex("${marker}MATH\\d+$marker")
    private val blankLine = Regex("\\n[ \\t]*\\n")
    private val closingLine = Regex("\\n[ \\t]*$")
    private val mathGlyphs = "\\^_{}∫∑∏√+-=<>".toSet()

    fun extract(source: String): Pair<String, List<MathSpan>> = Extractor(source).read()

    private class Extractor(private val source: String) {
        private val code = CodeRegions(source)
        private val masked = code.mask()
        private val spans = ArrayList<MathSpan>()
        private val text = StringBuilder(source.length)
        private var cursor = 0

        fun read(): Pair<String, List<MathSpan>> {
            while (cursor < source.length) {
                val codeEnd = code.endAt(cursor)
                when {
                    codeEnd != null -> copyTo(codeEnd)
                    source.startsWith("\\$", cursor) -> copyTo(cursor + 2)
                    source.startsWith("\\[", cursor) && bracket("\\]", display = true) -> Unit
                    source.startsWith("\\(", cursor) && bracket("\\)", display = false) -> Unit
                    source.startsWith("$$", cursor) && displayDollar() -> Unit
                    source[cursor] == '$' && singleDollar() -> Unit
                    else -> copyTo(cursor + 1)
                }
            }
            return text.toString() to spans
        }

        private fun copyTo(end: Int) {
            text.append(source, cursor, end)
            cursor = end
        }

        private fun formula(end: Int, width: Int, display: Boolean) {
            val body = source.substring(cursor + width, end)
            val span = MathSpan("${marker}MATH${spans.size}$marker", if (display) unquote(body) else body, display)
            spans.add(span)
            text.append(span.placeholder)
            cursor = end + width
        }

        private fun bracket(close: String, display: Boolean): Boolean {
            val end = source.indexOf(close, cursor + 2)
            if (end < 0) return false
            // Backslash delimiters retain their existing literal closer search.
            formula(end, 2, display)
            return true
        }

        private fun displayDollar(): Boolean {
            var end = source.indexOf("$$", cursor + 2)
            while (end >= 0 && masked[end]) end = source.indexOf("$$", end + 1)
            if (end < 0) return false
            val body = source.substring(cursor + 2, end)
            val plausible = '\n' !in body || (!blankLine.containsMatchIn(body) &&
                (closingLine.containsMatchIn(body) || body.any { it in "\\^_{}" }))
            if (!plausible) return false
            formula(end, 2, display = true)
            return true
        }

        private fun singleDollar(): Boolean {
            if (cursor + 1 == source.length || source[cursor + 1] in "$ ") return false
            var end = cursor + 1
            while (end < source.length) {
                val char = source[end]
                when {
                    char == '\\' && end + 1 < source.length -> end += 2
                    char == '$' && source[end - 1] != ' ' && !masked[end] &&
                        source.getOrNull(end + 1) !in '0'..'9' -> {
                        val body = source.substring(cursor + 1, end)
                        if (!inlineMath(body)) return false
                        formula(end, 1, display = false)
                        return true
                    }
                    char == '\n' -> return false
                    else -> end++
                }
            }
            return false
        }
    }

    /** Shared code recognition for opener skipping and dollar-closer exclusion. */
    private class CodeRegions(private val source: String) {
        // Index whole backtick runs once. Repeated unmatched runs no longer rescan
        // the remaining document to find an equally sized closing run.
        private val ticks = buildMap<Int, MutableList<Int>> {
            var at = source.indexOf('`')
            while (at >= 0) {
                val width = runLength(at)
                getOrPut(width) { ArrayList() }.add(at)
                at = source.indexOf('`', at + width)
            }
        }

        private fun lineStart(at: Int) = at == 0 || source[at - 1] == '\n' || source[at - 1] == '\r'

        private fun runLength(at: Int): Int {
            var end = at + 1
            while (end < source.length && source[end] == source[at]) end++
            return end - at
        }

        private fun afterLine(at: Int) = source.indexOf('\n', at).let { if (it < 0) source.length else it + 1 }

        fun endAt(at: Int): Int? {
            val char = source[at]
            if (char != '`' && !(char == '~' && lineStart(at))) return null
            val width = runLength(at)
            if (lineStart(at) && width >= 3) {
                var next = afterLine(at)
                while (next < source.length) {
                    if (source[next] == char && lineStart(next) && runLength(next) >= width) return afterLine(next)
                    next++
                }
                return source.length
            }
            if (char != '`') return null
            val starts = ticks[width].orEmpty()
            val found = starts.binarySearch(at + width)
            val next = starts.getOrNull(if (found < 0) -found - 1 else found)
            return next?.plus(width) ?: (at + width)
        }

        fun mask(): BooleanArray {
            val result = BooleanArray(source.length)
            var at = 0
            while (at < source.length) {
                val end = endAt(at)
                if (end == null) at++ else {
                    result.fill(true, at, end)
                    at = end
                }
            }
            return result
        }
    }

    private fun inlineMath(body: String): Boolean {
        if (body.isEmpty()) return false
        if (body.any { it in mathGlyphs }) return true
        if (body.first().isDigit() || body.first().isWhitespace() || body.last().isWhitespace()) return false
        return (body.length <= 30 && body.all(Char::isLetterOrDigit)) || body.length > 2
    }

    private fun unquote(body: String): String {
        if ('\n' !in body) return body
        val lines = body.split('\n').toMutableList()
        var marked = false
        for (index in 1 until lines.size) {
            val line = lines[index]
            val indent = line.take(3).takeWhile { it == ' ' }.length
            if (indent == line.length) continue
            if (line[indent] != '>') return body
            marked = true
            val start = indent + 1 + if (line.getOrNull(indent + 1) == ' ') 1 else 0
            lines[index] = line.substring(start)
        }
        return if (marked) lines.joinToString("\n") else body
    }

    fun restore(blocks: List<Block>, spans: List<MathSpan>): List<Block> {
        if (spans.isEmpty()) return blocks
        val known = spans.associateBy(MathSpan::placeholder)
        fun visit(block: Block): List<Block> = when (block) {
            is Block.Paragraph -> paragraph(block, known)
            is Block.Blockquote -> listOf(Block.Blockquote(block.blocks.flatMap(::visit)))
            else -> listOf(block)
        }
        return blocks.flatMap(::visit)
    }

    private fun paragraph(block: Block.Paragraph, known: Map<String, MathSpan>): List<Block> {
        if (marker !in block.content) return listOf(block)
        val result = ArrayList<Block>()
        val prose = StringBuilder()
        var from = 0
        fun flush() {
            if (prose.isNotBlank()) result.add(Block.Paragraph(prose.toString().trimEnd()))
            prose.clear()
        }
        for (match in placeholder.findAll(block.content)) {
            val span = known[match.value] ?: continue
            prose.append(block.content, from, match.range.first)
            if (span.isBlock) {
                flush()
                result.add(Block.MathBlock(span.latex))
            } else prose.append(match.value)
            from = match.range.last + 1
        }
        prose.append(block.content, from, block.content.length)
        flush()
        return result.ifEmpty { listOf(block) }
    }
}
