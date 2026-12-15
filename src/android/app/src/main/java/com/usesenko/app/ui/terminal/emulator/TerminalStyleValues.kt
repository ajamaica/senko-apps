package com.usesenko.app.ui.terminal.emulator

import androidx.compose.ui.graphics.Color

sealed class TerminalColor {
    object Default : TerminalColor()
    data class Indexed(val index: Int) : TerminalColor()
    data class Rgb(val r: Int, val g: Int, val b: Int) : TerminalColor()
}

object TerminalPalette {
    private val base = intArrayOf(
        0x000000, 0xcd0000, 0x00cd00, 0xcdcd00,
        0x0000ee, 0xcd00cd, 0x00cdcd, 0xe5e5e5,
        0x7f7f7f, 0xff0000, 0x00ff00, 0xffff00,
        0x5c5cff, 0xff00ff, 0x00ffff, 0xffffff,
    )
    private val cube = intArrayOf(0, 95, 135, 175, 215, 255)
    private fun indexed(index: Int): Color {
        val slot = index.coerceIn(0, 255)
        return when {
            slot < 16 -> Color(0xff000000.toInt() or base[slot])
            slot < 232 -> {
                val offset = slot - 16
                Color(cube[offset / 36], cube[(offset / 6) % 6], cube[offset % 6])
            }
            else -> (8 + (slot - 232) * 10).let { Color(it, it, it) }
        }
    }
    val defaultForeground: Color = Color(242, 234, 223)
    val defaultBackground: Color = Color(32, 30, 26)

    fun resolve(color: TerminalColor, isForeground: Boolean, bold: Boolean = false): Color = when (color) {
        TerminalColor.Default -> if (isForeground) defaultForeground else defaultBackground
        is TerminalColor.Rgb -> Color(color.r, color.g, color.b)
        is TerminalColor.Indexed -> indexed(
            if (isForeground && bold && color.index < 8) color.index + 8 else color.index
        )
    }
}

@JvmInline
value class TextAttributes(val bits: Int = 0) {
    fun has(flag: Int): Boolean = bits and flag != 0
    fun with(flag: Int): TextAttributes = TextAttributes(bits or flag)
    fun without(flag: Int): TextAttributes = TextAttributes(bits and flag.inv())
    companion object {
        const val BOLD = 1
        const val DIM = 2
        const val ITALIC = 4
        const val UNDERLINE = 8
        const val BLINK = 16
        const val INVERSE = 32
        const val HIDDEN = 64
        const val STRIKETHROUGH = 128
    }
}

data class TerminalCell(
    val char: Int = ' '.code,
    val foreground: TerminalColor = TerminalColor.Default,
    val background: TerminalColor = TerminalColor.Default,
    val attributes: TextAttributes = TextAttributes(),
    val width: Int = 1,
    val isWideTrailer: Boolean = false,
) {
    companion object { val BLANK = TerminalCell() }
}

data class CursorStyle(
    var foreground: TerminalColor = TerminalColor.Default,
    var background: TerminalColor = TerminalColor.Default,
    var attributes: TextAttributes = TextAttributes(),
) {
    fun makeCell(char: Int, width: Int = 1): TerminalCell =
        TerminalCell(char, foreground, background, attributes, width, isWideTrailer = false)
}

enum class CursorShape { BLOCK, UNDERLINE, BAR }
