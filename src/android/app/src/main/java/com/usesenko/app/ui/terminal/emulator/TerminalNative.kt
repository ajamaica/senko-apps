package com.usesenko.app.ui.terminal.emulator

import androidx.annotation.Keep
import java.lang.ref.PhantomReference
import java.lang.ref.ReferenceQueue
import java.util.concurrent.ConcurrentHashMap
import kotlin.concurrent.thread

/**
 * The shared core's terminal (`senko_terminal.h`) through `terminal_jni.c`: the state machine that takes a program's output
 * and keeps the two screens. A handle is one terminal; every call takes the terminal's own lock, so one thread may feed
 * while another reads.
 */
@Keep
internal object TerminalNative {
    init { System.loadLibrary("senko_core_jni") }

    /** Which screen a call reads: the one in use, the primary one (with the scrollback) or the alternate one. */
    const val ACTIVE = 0

    /** Where each field of the core's `StState` is in the array a call fills. */
    const val STATE_FIELDS = 17
    const val VERSION = 0
    const val VIEW_EPOCH = 5
    const val COLS = 7
    const val ROWS = 8
    const val SCROLLBACK = 9
    const val CURSOR_ROW = 10
    const val CURSOR_COL = 11
    const val CURSOR_SHAPE = 15
    const val FLAGS = 16

    /** `StState.flags`. */
    const val ALTERNATE_ACTIVE = 1
    const val APPLICATION_CURSOR_KEYS = 2
    const val AUTO_WRAP = 4
    const val ORIGIN_MODE = 8
    const val CURSOR_VISIBLE = 16
    const val BRACKETED_PASTE = 32
    const val APPLICATION_KEYPAD = 64
    const val HAS_RESPONSES = 256
    const val HAS_NOTES = 512

    /** A cell is four ints: the character and these flags, the foreground, the background, the attributes. */
    const val CELL_INTS = 4
    const val SCALAR = 0x001FFFFF
    const val WIDE = 0x40000000
    const val TRAILER = Int.MIN_VALUE

    external fun create(cols: Int, rows: Int, scrollback: Int): Long
    external fun free(handle: Long)
    /** Feeds `length` bytes of program output; returns the flags afterwards. */
    external fun feed(handle: Long, bytes: ByteArray, length: Int): Int
    external fun resize(handle: Long, cols: Int, rows: Int)
    external fun state(handle: Long, screen: Int, out: LongArray)
    /**
     * Copies the `count` lines that end `back` lines above the screen's last one into `cells` (`stride` cells a line), and
     * the state they belong to into `out`, in one step. Returns the widest line's width.
     */
    external fun readTail(handle: Long, screen: Int, back: Int, count: Int, stride: Int, cells: IntArray, out: LongArray): Int
    /** The oldest reply to a device query that was not taken yet, or null. */
    external fun takeResponse(handle: Long): ByteArray?
    /** The oldest `OSC 1337` payload that was not taken yet, as UTF-8, or null. */
    external fun takeNote(handle: Long): ByteArray?
}

/**
 * Owns one terminal of the shared core. Its memory is the core's, so it is given back when nothing refers to this object
 * any more; every call keeps the object alive until the core has returned.
 */
internal class TerminalCore(cols: Int, rows: Int, scrollback: Int) {
    private val handle = TerminalNative.create(cols, rows, scrollback)
    /** Written after each call: the object cannot be collected, and its terminal freed, while the call runs. */
    @Volatile private var used = 0

    init { Reaper.watch(this, handle) }

    fun feed(bytes: ByteArray, length: Int): Int = TerminalNative.feed(handle, bytes, length).also { used = 1 }
    fun resize(cols: Int, rows: Int) { TerminalNative.resize(handle, cols, rows); used = 1 }
    fun state(out: LongArray) { TerminalNative.state(handle, TerminalNative.ACTIVE, out); used = 1 }
    fun readTail(back: Int, count: Int, stride: Int, cells: IntArray, out: LongArray): Int =
        TerminalNative.readTail(handle, TerminalNative.ACTIVE, back, count, stride, cells, out).also { used = 1 }
    fun takeResponse(): ByteArray? = TerminalNative.takeResponse(handle).also { used = 1 }
    fun takeNote(): String? = TerminalNative.takeNote(handle)?.toString(Charsets.UTF_8).also { used = 1 }

    /** Frees the terminals of collected owners. */
    private object Reaper {
        private class Owned(owner: TerminalCore, val handle: Long, queue: ReferenceQueue<TerminalCore>) :
            PhantomReference<TerminalCore>(owner, queue)

        private val collected = ReferenceQueue<TerminalCore>()
        private val watched = ConcurrentHashMap.newKeySet<Owned>()

        init {
            thread(name = "senko-terminal-reaper", isDaemon = true) {
                while (true) {
                    val gone = collected.remove() as Owned
                    watched.remove(gone)
                    TerminalNative.free(gone.handle)
                }
            }
        }

        fun watch(owner: TerminalCore, handle: Long) { watched.add(Owned(owner, handle, collected)) }
    }
}

/**
 * The lines a terminal view shows at one moment, as the core packs them, and the cursor among them. A view keeps one and
 * reads into it every frame ([TerminalEmulator.read]), so a frame allocates nothing.
 */
class TerminalFrame {
    var cols = 0
        private set
    var rows = 0
        private set
    /** `rows` lines of `cols` cells, [TerminalNative.CELL_INTS] ints a cell. */
    var cells = IntArray(0)
        private set
    internal val state = LongArray(TerminalNative.STATE_FIELDS)
    /** The cursor's row among these lines; outside `0 until rows` when it is scrolled out of them. */
    var cursorRow = 0
        internal set
    val cursorCol: Int get() = state[TerminalNative.CURSOR_COL].toInt()
    val cursorVisible: Boolean get() = state[TerminalNative.FLAGS].toInt() and TerminalNative.CURSOR_VISIBLE != 0
    val cursorShape: CursorShape get() = CursorShape.of(state[TerminalNative.CURSOR_SHAPE].toInt())

    internal fun reserve(cols: Int, rows: Int) {
        this.cols = cols
        this.rows = rows
        val needed = cols * rows * TerminalNative.CELL_INTS
        if (cells.size < needed) cells = IntArray(needed)
    }

    /** Where the cell at `row`, `col` starts in [cells]. */
    fun index(row: Int, col: Int): Int = (row * cols + col) * TerminalNative.CELL_INTS
    /** The Unicode scalar at `row`, `col`; 0 for a blank or the right half of a wide character. */
    fun scalar(row: Int, col: Int): Int = cells[index(row, col)] and TerminalNative.SCALAR
}
