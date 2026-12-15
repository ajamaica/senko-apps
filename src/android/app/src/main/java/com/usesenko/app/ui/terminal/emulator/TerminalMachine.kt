package com.usesenko.app.ui.terminal.emulator

import androidx.compose.runtime.State
import androidx.compose.runtime.mutableStateOf

/** Public terminal session state, with byte decoding separated from cell storage. */
class TerminalEmulator(cols: Int = 80, rows: Int = 24) {
    private val parser = AnsiParser()
    private val revision = mutableStateOf(0L)
    val version: State<Long> = revision
    val primaryBuffer = TerminalBuffer(cols, rows)
    val alternateBuffer = TerminalBuffer(cols, rows, 0).apply { scrollbackEnabled = false }
    var isAlternateActive = false
        private set
    val activeBuffer: TerminalBuffer get() = if (isAlternateActive) alternateBuffer else primaryBuffer
    var applicationCursorKeys = false
        private set
    var autoWrap = true
        private set
    var cursorVisible = true
        private set
    var bracketedPaste = false
        private set
    var applicationKeypad = false
        private set
    var originMode = false
        private set
    var cursorShape = CursorShape.BLOCK
        private set
    var title = ""
        private set
    var onResponse: ((ByteArray) -> Unit)? = null
    /**
     * True: the output's host markers (`OSC 1337 ; SenkoOpenURL=…`) are drawn as nothing and offered to no one. A Code
     * project's run sets it (its output is untrusted bytes: no marker acts). False by default: every other terminal as before.
     */
    var ignoresHostMarkers = false
    private var lookback = 0
    var scrollOffset: Int
        get() = lookback
        set(value) {
            val bounded = value.coerceIn(0, activeBuffer.scrollback.size)
            if (bounded != lookback) { lookback = bounded; changed() }
        }
    val cols: Int get() = activeBuffer.cols
    val rows: Int get() = activeBuffer.rows
    private var pen = CursorStyle()
    private val selection = mutableStateOf<IntArray?>(null)
    val selectionRect: State<IntArray?> = selection

    private fun changed() { revision.value = revision.value + 1 }
    fun feed(bytes: ByteArray, len: Int = bytes.size) {
        parser.feed(bytes, len, ::dispatch)
        changed()
    }
    fun visibleLines(): List<Array<TerminalCell>> {
        val page = activeBuffer
        if (isAlternateActive || lookback == 0) return page.grid.toList()
        val historySize = page.scrollback.size
        val end = (historySize + page.grid.size - lookback).coerceAtLeast(0)
        val first = (end - rows).coerceAtLeast(0)
        return List(end - first) { offset ->
            val index = first + offset
            val line = if (index < historySize) page.scrollback[index] else page.grid[index - historySize]
            if (line.size == cols) line else Array(cols) { col -> line.getOrNull(col) ?: TerminalCell.BLANK }
        }
    }
    fun resize(newCols: Int, newRows: Int) {
        if (newCols == cols && newRows == rows) return
        primaryBuffer.resize(newCols, newRows)
        alternateBuffer.resize(newCols, newRows)
        changed()
    }
    fun cursorPos(): Pair<Int, Int> = activeBuffer.cursorCol to activeBuffer.cursorRow
    fun setSelectionRect(col1: Int, row1: Int, col2: Int, row2: Int) {
        selection.value = intArrayOf(col1, row1, col2, row2)
        changed()
    }
    fun clearSelectionRect() {
        if (selection.value != null) { selection.value = null; changed() }
    }
    fun getSelectedText(col1: Int, row1: Int, col2: Int, row2: Int): String {
        val lines = visibleLines()
        if (lines.isEmpty()) return ""
        val startRow = minOf(row1, row2).coerceIn(0, lines.lastIndex)
        val endRow = maxOf(row1, row2).coerceIn(0, lines.lastIndex)
        val forward = row1 < row2 || (row1 == row2 && col1 <= col2)
        val firstCol = if (forward) col1 else col2
        val lastCol = if (forward) col2 else col1
        return (startRow..endRow).joinToString("\n") { row ->
            val line = lines[row]
            val start = (if (row == startRow) firstCol else 0).coerceAtLeast(0)
            val end = (if (row == endRow) lastCol else line.lastIndex).coerceAtMost(line.lastIndex)
            buildString {
                for (col in start..end) if (line[col].char != 0) appendCodePoint(line[col].char)
            }.trimEnd(' ')
        }
    }

    private fun dispatch(action: ParsedAction) {
        val page = activeBuffer
        when (action) {
            is ParsedAction.Printable -> page.writeChar(action.codePoint, pen, autoWrap)
            is ParsedAction.ControlChar -> when (action.byte) {
                8 -> page.moveCursorBackward(1)
                9 -> page.tabForward()
                10, 11, 12 -> page.lineFeed()
                13 -> page.carriageReturn()
            }
            is ParsedAction.EscDispatch -> when (action.char) {
                '7' -> page.saveCursor(pen)
                '8' -> pen = page.restoreCursor()
                'D' -> page.lineFeed()
                'E' -> { page.carriageReturn(); page.lineFeed() }
                'M' -> page.reverseIndex()
                '=' -> applicationKeypad = true
                '>' -> applicationKeypad = false
                'c' -> resetTerminal()
            }
            is ParsedAction.CsiDispatch -> command(action)
            is ParsedAction.OscDispatch -> when (action.command) {
                0, 2 -> title = action.payload
                1337 -> if (!ignoresHostMarkers) {
                    val prefix = "SenkoOpenURL="
                    if (action.payload.startsWith(prefix)) {
                        val offered = action.payload.removePrefix(prefix)
                        if (offered.isNotEmpty()) com.usesenko.app.terminal.SenkoOpenUrlBroker.offer(offered)
                    }
                }
            }
        }
    }

    private fun respond(text: String) { onResponse?.invoke(text.toByteArray()) }
    private fun command(action: ParsedAction.CsiDispatch) {
        val params = action.params
        val page = activeBuffer
        val final = action.finalByte
        if (action.intermediate == '?') {
            params.forEach { mode(it, final == 'h') }
            return
        }
        if (action.intermediate == '>') {
            if (final == 'c') respond("\u001b[>0;0;0c")
            return
        }
        if (action.intermediate == ' ') {
            if (final == 'q') cursorShape = when (params.firstOrNull() ?: 0) {
                0, 1, 2 -> CursorShape.BLOCK
                3, 4 -> CursorShape.UNDERLINE
                5, 6 -> CursorShape.BAR
                else -> cursorShape
            }
            return
        }
        fun value(index: Int = 0): Int = (params.getOrNull(index) ?: 1).coerceAtLeast(1)
        val count = value()
        when (final) {
            'A' -> page.moveCursorUp(count)
            'B' -> page.moveCursorDown(count)
            'C' -> page.moveCursorForward(count)
            'D' -> page.moveCursorBackward(count)
            'E' -> { page.moveCursorDown(count); page.carriageReturn() }
            'F' -> { page.moveCursorUp(count); page.carriageReturn() }
            'G' -> page.moveCursorToColumn(count - 1)
            'd' -> page.moveCursorTo(page.cursorCol, count - 1)
            'H', 'f' -> page.moveCursorTo(value(1) - 1, value() - 1 + if (originMode) page.scrollTop else 0)
            'I' -> repeat(count.coerceAtLeast(0)) { page.tabForward() }
            'J' -> page.eraseInDisplay(params.firstOrNull() ?: 0)
            'K' -> page.eraseInLine(params.firstOrNull() ?: 0)
            'X' -> page.eraseCharacters(count)
            '@' -> page.insertCharacters(count)
            'P' -> page.deleteCharacters(count)
            'L' -> page.insertLines(count)
            'M' -> page.deleteLines(count)
            'S' -> page.scrollUp(count)
            'T' -> page.scrollDown(count)
            's' -> page.saveCursor(pen)
            'u' -> pen = page.restoreCursor()
            'r' -> {
                page.setScrollRegion(params.getOrNull(0) ?: 1, params.getOrNull(1) ?: rows)
                page.moveCursorTo(0, if (originMode) page.scrollTop else 0)
            }
            'm' -> rendition(params)
            'n' -> when (params.firstOrNull()) {
                5 -> respond("\u001b[0n")
                6 -> respond("\u001b[${page.cursorRow + 1};${page.cursorCol + 1}R")
            }
            'c' -> if ((params.firstOrNull() ?: 0) == 0) respond("\u001b[?62;22c")
        }
    }

    private fun mode(number: Int, enabled: Boolean) {
        when (number) {
            1 -> applicationCursorKeys = enabled
            6 -> { originMode = enabled; activeBuffer.moveCursorTo(0, if (enabled) activeBuffer.scrollTop else 0) }
            7 -> autoWrap = enabled
            25 -> cursorVisible = enabled
            2004 -> bracketedPaste = enabled
            47, 1047 -> alternate(enabled)
            1048 -> if (enabled) activeBuffer.saveCursor(pen) else pen = activeBuffer.restoreCursor()
            1049 -> if (enabled) {
                primaryBuffer.saveCursor(pen)
                alternate(enabled)
                alternateBuffer.eraseInDisplay(2)
            } else {
                alternate(false)
                pen = primaryBuffer.restoreCursor()
            }
        }
    }
    private fun alternate(enabled: Boolean) {
        if (enabled != isAlternateActive) {
            isAlternateActive = enabled
            if (enabled) {
                alternateBuffer.setScrollRegion(1, alternateBuffer.rows)
                alternateBuffer.moveCursorTo(0, 0)
            }
        }
    }
    private fun resetTerminal() {
        isAlternateActive = false
        for (buffer in listOf(primaryBuffer, alternateBuffer)) {
            buffer.eraseInDisplay(3)
            buffer.setScrollRegion(1, buffer.rows)
            buffer.moveCursorTo(0, 0)
        }
        pen = CursorStyle()
        applicationCursorKeys = false
        autoWrap = true
        cursorVisible = true
        bracketedPaste = false
        applicationKeypad = false
        originMode = false
        cursorShape = CursorShape.BLOCK
        lookback = 0
        parser.reset()
    }

    private fun rendition(values: IntArray) {
        if (values.isEmpty()) { pen = CursorStyle(); return }
        var index = 0
        while (index < values.size) {
            val code = values[index++]
            when (code) {
                0 -> pen = CursorStyle()
                1 -> pen.attributes = pen.attributes.with(TextAttributes.BOLD)
                2 -> pen.attributes = pen.attributes.with(TextAttributes.DIM)
                3 -> pen.attributes = pen.attributes.with(TextAttributes.ITALIC)
                4, 21 -> pen.attributes = pen.attributes.with(TextAttributes.UNDERLINE)
                5 -> pen.attributes = pen.attributes.with(TextAttributes.BLINK)
                7 -> pen.attributes = pen.attributes.with(TextAttributes.INVERSE)
                8 -> pen.attributes = pen.attributes.with(TextAttributes.HIDDEN)
                9 -> pen.attributes = pen.attributes.with(TextAttributes.STRIKETHROUGH)
                22 -> pen.attributes = pen.attributes.without(TextAttributes.BOLD or TextAttributes.DIM)
                23 -> pen.attributes = pen.attributes.without(TextAttributes.ITALIC)
                24 -> pen.attributes = pen.attributes.without(TextAttributes.UNDERLINE)
                25 -> pen.attributes = pen.attributes.without(TextAttributes.BLINK)
                27 -> pen.attributes = pen.attributes.without(TextAttributes.INVERSE)
                28 -> pen.attributes = pen.attributes.without(TextAttributes.HIDDEN)
                29 -> pen.attributes = pen.attributes.without(TextAttributes.STRIKETHROUGH)
                in 30..37 -> pen.foreground = TerminalColor.Indexed(code - 30)
                in 40..47 -> pen.background = TerminalColor.Indexed(code - 40)
                in 90..97 -> pen.foreground = TerminalColor.Indexed(code - 90 + 8)
                in 100..107 -> pen.background = TerminalColor.Indexed(code - 100 + 8)
                39 -> pen.foreground = TerminalColor.Default
                49 -> pen.background = TerminalColor.Default
                38, 48 -> {
                    var color: TerminalColor? = null
                    when (values.getOrNull(index)) {
                        5 -> { index++; if (index < values.size) color = TerminalColor.Indexed(values[index++].coerceIn(0, 255)) }
                        2 -> {
                            index++
                            if (index + 2 < values.size) {
                                color = TerminalColor.Rgb(values[index].coerceIn(0, 255), values[index + 1].coerceIn(0, 255), values[index + 2].coerceIn(0, 255))
                                index += 3
                            }
                        }
                    }
                    if (color != null) { if (code == 38) pen.foreground = color else pen.background = color }
                }
            }
        }
    }
}
