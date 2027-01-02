package com.usesenko.app.ui.terminal.emulator

import androidx.compose.runtime.mutableIntStateOf
import com.usesenko.app.terminal.SenkoOpenUrlBroker

/**
 * One terminal: a program's output goes in, and the screen it makes is read back a frame at a time. The state machine is
 * the shared core's ([TerminalNative]); this is its owner in the app.
 *
 * [feed] may run on the thread that reads the program while the screen is read and resized on the main thread: the core
 * takes its own lock for each call. Replies to device queries go to [onResponse] and a change is told to [onChange], both
 * on the thread that fed.
 */
class TerminalEmulator(cols: Int = 80, rows: Int = 24) {
    private val core = TerminalCore(cols.coerceIn(1, MAX_COLUMNS), rows.coerceIn(1, MAX_ROWS), SCROLLBACK)
    @Volatile var cols = cols.coerceIn(1, MAX_COLUMNS)
        private set
    @Volatile var rows = rows.coerceIn(1, MAX_ROWS)
        private set
    /** `StState.flags` after the last feed. */
    @Volatile private var flags = TerminalNative.AUTO_WRAP or TerminalNative.CURSOR_VISIBLE
    /** The modes a screen is composed from, as state: a composable that reads one is told when it changes. */
    private val modes = mutableIntStateOf(0)
    val isAlternateActive: Boolean get() = flags and TerminalNative.ALTERNATE_ACTIVE != 0
    val applicationCursorKeys: Boolean get() = modes.intValue and TerminalNative.APPLICATION_CURSOR_KEYS != 0
    val bracketedPaste: Boolean get() = modes.intValue and TerminalNative.BRACKETED_PASTE != 0
    val autoWrap: Boolean get() = flags and TerminalNative.AUTO_WRAP != 0
    val cursorVisible: Boolean get() = flags and TerminalNative.CURSOR_VISIBLE != 0
    val applicationKeypad: Boolean get() = flags and TerminalNative.APPLICATION_KEYPAD != 0
    val originMode: Boolean get() = flags and TerminalNative.ORIGIN_MODE != 0
    @Volatile var onResponse: ((ByteArray) -> Unit)? = null
    /** Called after every change to what a frame would hold: output, a resize, a scroll. */
    @Volatile var onChange: (() -> Unit)? = null
    /**
     * True: the output's host markers (`OSC 1337 ; SenkoOpenURL=…`) are drawn as nothing and offered to no one. A Code
     * project's run sets it (its output is untrusted bytes: no marker acts). False by default: every other terminal as before.
     */
    @Volatile var ignoresHostMarkers = false
    private val state = LongArray(TerminalNative.STATE_FIELDS)
    private var lookback = 0
    /** The core's `view_epoch` at the last frame: it moves when the terminal is reset or the alternate screen is entered. */
    private var viewEpoch = 0L
    /** How many lines above the newest one the frame ends, at most the lines that have scrolled off. Main thread. */
    var scrollOffset: Int
        get() = lookback
        set(value) {
            core.state(state)
            val bounded = value.coerceIn(0, state[TerminalNative.SCROLLBACK].toInt())
            if (bounded != lookback) { lookback = bounded; onChange?.invoke() }
        }

    fun feed(bytes: ByteArray, len: Int = bytes.size) {
        val now = core.feed(bytes, len)
        flags = now
        if (now and TerminalNative.HAS_RESPONSES != 0) {
            while (true) { val reply = core.takeResponse() ?: break; onResponse?.invoke(reply) }
        }
        if (now and TerminalNative.HAS_NOTES != 0) {
            while (true) { val note = core.takeNote() ?: break; hostMarker(note) }
        }
        val composed = now and (TerminalNative.APPLICATION_CURSOR_KEYS or TerminalNative.BRACKETED_PASTE)
        if (composed != modes.intValue) modes.intValue = composed
        onChange?.invoke()
    }

    /** The payload of an `OSC 1337` the program printed: `SenkoOpenURL=<address>` is offered to the app. */
    private fun hostMarker(payload: String) {
        if (ignoresHostMarkers || !payload.startsWith(OPEN_URL)) return
        val offered = payload.substring(OPEN_URL.length)
        if (offered.isNotEmpty()) SenkoOpenUrlBroker.offer(offered)
    }

    fun resize(newCols: Int, newRows: Int) {
        val columns = newCols.coerceIn(1, MAX_COLUMNS)
        val lines = newRows.coerceIn(1, MAX_ROWS)
        if (columns == cols && lines == rows) return
        core.resize(columns, lines)
        cols = columns
        rows = lines
        onChange?.invoke()
    }

    /** Fills [frame] with the lines on show now ([scrollOffset] lines back) and the cursor among them. Main thread. */
    fun read(frame: TerminalFrame) {
        while (true) {
            frame.reserve(cols, rows)
            core.readTail(lookback, frame.rows, frame.cols, frame.cells, frame.state)
            val epoch = frame.state[TerminalNative.VIEW_EPOCH]
            if (epoch != viewEpoch) {
                viewEpoch = epoch
                if (lookback != 0) { lookback = 0; continue }
            }
            // A resize on another thread between the two lines above: the frame is read again at the new size.
            if (frame.state[TerminalNative.COLS].toInt() == frame.cols && frame.state[TerminalNative.ROWS].toInt() == frame.rows) break
            cols = frame.state[TerminalNative.COLS].toInt()
            rows = frame.state[TerminalNative.ROWS].toInt()
        }
        // The program can clear what has scrolled off: the frame is then no further back than what is left.
        lookback = lookback.coerceAtMost(frame.state[TerminalNative.SCROLLBACK].toInt())
        frame.cursorRow = frame.state[TerminalNative.CURSOR_ROW].toInt() + lookback
    }

    /** The text between two cells of the lines on show, in reading order, lines joined by a line feed. */
    fun getSelectedText(col1: Int, row1: Int, col2: Int, row2: Int): String {
        val frame = TerminalFrame().also(::read)
        if (frame.rows == 0 || frame.cols == 0) return ""
        val startRow = minOf(row1, row2).coerceIn(0, frame.rows - 1)
        val endRow = maxOf(row1, row2).coerceIn(0, frame.rows - 1)
        val forward = row1 < row2 || (row1 == row2 && col1 <= col2)
        val firstCol = if (forward) col1 else col2
        val lastCol = if (forward) col2 else col1
        return (startRow..endRow).joinToString("\n") { row ->
            val start = (if (row == startRow) firstCol else 0).coerceAtLeast(0)
            val end = (if (row == endRow) lastCol else frame.cols - 1).coerceAtMost(frame.cols - 1)
            buildString {
                for (col in start..end) {
                    val cell = frame.cells[frame.index(row, col)]
                    if (cell and TerminalNative.TRAILER == 0) appendCodePoint((cell and TerminalNative.SCALAR).takeIf { it != 0 } ?: ' '.code)
                }
            }.trimEnd(' ')
        }
    }

    private companion object {
        /** Lines kept after they scroll off the primary screen. */
        const val SCROLLBACK = 2000
        /** A layout value past these is not a screen: the grid is never made wider or taller. */
        const val MAX_COLUMNS = 1024
        const val MAX_ROWS = 512
        const val OPEN_URL = "SenkoOpenURL="
    }
}
