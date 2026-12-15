package com.usesenko.app.ui.chat.text

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect

/**
 * A fixed monospace layout for selection-geometry tests: every character is [cellW] x [cellH], lines
 * break only at '\n' (the newline itself has a zero-width box at the end of its line).
 */
internal class GridLayout(private val text: String, private val cellW: Float = 10f, private val cellH: Float = 20f) : ShardLayout {
    /** Start offset of each line. */
    private val starts: List<Int> = buildList {
        add(0)
        text.forEachIndexed { i, c -> if (c == '\n') add(i + 1) }
    }

    override val textLength: Int get() = text.length
    override val lineCount: Int get() = starts.size

    override fun lineOf(offset: Int): Int {
        val o = offset.coerceIn(0, text.length)
        return starts.indexOfLast { it <= o }.coerceAtLeast(0)
    }

    override fun lineStart(line: Int): Int = starts[line]
    override fun lineEnd(line: Int): Int = if (line + 1 < starts.size) starts[line + 1] else text.length
    override fun lineTop(line: Int): Float = line * cellH
    override fun lineBottom(line: Int): Float = (line + 1) * cellH

    private fun contentLength(line: Int): Int {
        val end = lineEnd(line)
        val hasBreak = end > lineStart(line) && text[end - 1] == '\n'
        return end - lineStart(line) - if (hasBreak) 1 else 0
    }

    override fun lineRight(line: Int): Float = contentLength(line) * cellW

    override fun box(offset: Int): Rect {
        require(offset in text.indices) { "offset $offset outside 0..${text.length - 1}" }
        val line = lineOf(offset)
        val col = offset - starts[line]
        val left = col * cellW
        val width = if (text[offset] == '\n') 0f else cellW
        return Rect(left, line * cellH, left + width, (line + 1) * cellH)
    }

    override fun offsetAt(position: Offset): Int {
        val line = (position.y / cellH).toInt().coerceIn(0, starts.size - 1)
        val col = Math.round(position.x / cellW).coerceIn(0, contentLength(line))
        return starts[line] + col
    }
}
