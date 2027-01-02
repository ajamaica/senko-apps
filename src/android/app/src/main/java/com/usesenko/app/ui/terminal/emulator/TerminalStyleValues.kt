package com.usesenko.app.ui.terminal.emulator

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb

/** The terminal's colours, from the colours of a cell as the core packs them. */
object TerminalPalette {
    private val base = intArrayOf(
        0x000000, 0xcd0000, 0x00cd00, 0xcdcd00,
        0x0000ee, 0xcd00cd, 0x00cdcd, 0xe5e5e5,
        0x7f7f7f, 0xff0000, 0x00ff00, 0xffff00,
        0x5c5cff, 0xff00ff, 0x00ffff, 0xffffff,
    )
    private val cube = intArrayOf(0, 95, 135, 175, 215, 255)
    private const val OPAQUE = 0xff000000.toInt()
    /** The 256 palette entries as ARGB: 16 named colours, a 6×6×6 cube and 24 greys. */
    private val indexed = IntArray(256) { slot ->
        when {
            slot < 16 -> OPAQUE or base[slot]
            slot < 232 -> (slot - 16).let { OPAQUE or (cube[it / 36] shl 16) or (cube[(it / 6) % 6] shl 8) or cube[it % 6] }
            else -> (8 + (slot - 232) * 10).let { OPAQUE or (it shl 16) or (it shl 8) or it }
        }
    }
    val defaultForeground: Color = Color(242, 234, 223)
    val defaultBackground: Color = Color(32, 30, 26)
    val defaultForegroundArgb: Int = defaultForeground.toArgb()
    val defaultBackgroundArgb: Int = defaultBackground.toArgb()

    /**
     * ARGB of a cell colour (`StCell.fg`, `StCell.bg`): 0 the default, `1 shl 24 or n` a palette entry, `2 shl 24 or rgb`.
     * Bold text in one of the first eight colours takes its bright twin.
     */
    fun argb(packed: Int, isForeground: Boolean, bold: Boolean = false): Int = when (packed ushr 24) {
        1 -> (packed and 255).let { indexed[if (isForeground && bold && it < 8) it + 8 else it] }
        2 -> OPAQUE or (packed and 0xffffff)
        else -> if (isForeground) defaultForegroundArgb else defaultBackgroundArgb
    }
}

/** `StCell.attrs`. */
object TextAttributes {
    const val BOLD = 1
    const val DIM = 2
    const val ITALIC = 4
    const val UNDERLINE = 8
    const val BLINK = 16
    const val INVERSE = 32
    const val HIDDEN = 64
    const val STRIKETHROUGH = 128
}

enum class CursorShape {
    BLOCK, UNDERLINE, BAR;

    companion object {
        /** `StState.cursor_shape`. */
        fun of(value: Int): CursorShape = when (value) { 1 -> UNDERLINE; 2 -> BAR; else -> BLOCK }
    }
}
