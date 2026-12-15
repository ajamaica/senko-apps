package com.usesenko.app.code.senko.cards

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle

/**
 * Text from a command or a path, shown so that what the person reads is what runs. The characters drawn as they are
 * form an allowlist, the command classifier's (`src/shared/core/code/engine/src/visible.rs`: a command holding anything
 * else always asks): printable ASCII, tab, line breaks, and other characters that are alphanumeric (Alphabetic, or a
 * number category), or combining marks attached to one, except the invisible letters (U+115F, U+1160, U+3164, U+FFA0, U+2800) and the marks that draw
 * nothing (variation selectors, the grapheme joiner, Mongolian and Khmer invisible marks). Everything else (controls,
 * bidi marks and isolates, zero-width and format characters, every space but U+0020, symbols, emoji, private-use and
 * unassigned code points) is drawn as an escape like `\u{202E}`. `\r` shows as `\r`, a line break as `↵` before the
 * break, and trailing spaces and tabs of a line as `␠` and `\t`. The marker characters are escaped too (they aren't
 * letters), so the text can't forge an escape that looks like one: escapes are drawn in ember, typed text isn't. Drawn
 * left to right. iOS twin: Code/Senko/Cards/CodeVisibleText.swift.
 */
object CodeVisibleText {
    private const val NEWLINE = "↵"
    private const val TRAILING_SPACE = "␠"

    /** One piece of the shown text: as typed, or an escape. */
    data class Piece(val text: String, val escape: Boolean)

    fun pieces(text: String): List<Piece> {
        val out = ArrayList<Piece>()
        // The run being built, appended in place (linear in the text's length: a 64 KiB hover escapes in one pass).
        val run = StringBuilder()
        var runEscape = false
        fun add(s: String, escape: Boolean) {
            if (escape != runEscape && run.isNotEmpty()) {
                out += Piece(run.toString(), runEscape)
                run.setLength(0)
            }
            runEscape = escape
            run.append(s)
        }
        val lines = text.split('\n')
        lines.forEachIndexed { index, line ->
            val points = line.codePoints().toArray()
            // Trailing spaces and tabs of the line.
            var end = points.size
            while (end > 0 && (points[end - 1] == ' '.code || points[end - 1] == '\t'.code)) end -= 1
            // Whether the code point before is a base a combining mark can attach to (shown plain, a letter or digit).
            var base = false
            for (i in 0 until end) {
                val cp = points[i]
                val shown = when {
                    cp == '\t'.code -> true.also { base = false }
                    cp in 0x20..0x7E -> true.also { base = Character.isLetterOrDigit(cp) }
                    isCombiningMark(cp) -> base && !drawsNothing(cp)
                    isAlphanumeric(cp) && cp !in INVISIBLE_LETTERS -> true.also { base = true }
                    else -> false
                }
                if (shown) {
                    add(String(Character.toChars(cp)), false)
                } else {
                    base = false
                    add(escape(cp), true)
                }
            }
            for (i in end until points.size) add(if (points[i] == ' '.code) TRAILING_SPACE else "\\t", true)
            if (index < lines.size - 1) {
                add(NEWLINE, true)
                add("\n", false)
            }
        }
        if (run.isNotEmpty()) out += Piece(run.toString(), runEscape)
        return out
    }

    /** The shown text, plain. */
    fun plain(text: String): String = pieces(text).joinToString("") { it.text }

    /**
     * The shown text with escapes in [escapeColor]. Each run of right-to-left letters is set apart by left-to-right
     * marks, so the characters between such runs never reorder (`cat א > ב` is not drawn `cat ב < א`): drawn left to
     * right, what shows is in the order that runs. The marks are only in what is drawn ([plain] has none).
     */
    fun annotated(text: String, escapeColor: Color): AnnotatedString = buildAnnotatedString {
        for (piece in pieces(text)) {
            if (piece.escape) withStyle(SpanStyle(color = escapeColor)) { append(piece.text) } else append(isolatingRightToLeft(piece.text))
        }
    }

    private const val LEFT_TO_RIGHT_MARK = 0x200E

    /** [text] with a left-to-right mark before and after every run of right-to-left letters (and the marks attached to them). */
    fun isolatingRightToLeft(text: String): String {
        if (text.codePoints().noneMatch(::isRightToLeft)) return text
        val out = StringBuilder(text.length + 8)
        var inRun = false
        text.codePoints().forEach { cp ->
            val rtl = isRightToLeft(cp) || (inRun && isCombiningMark(cp))
            if (rtl != inRun) { out.appendCodePoint(LEFT_TO_RIGHT_MARK); inRun = rtl }
            out.appendCodePoint(cp)
        }
        if (inRun) out.appendCodePoint(LEFT_TO_RIGHT_MARK)
        return out.toString()
    }

    /**
     * The right-to-left scripts' blocks: Hebrew, Arabic, Syriac, Thaana, NKo, Samaritan, Mandaic and their supplements,
     * the Hebrew and Arabic presentation forms, and the historic right-to-left blocks of the supplementary planes.
     */
    private fun isRightToLeft(cp: Int): Boolean =
        cp in 0x0590..0x08FF || cp in 0xFB1D..0xFDFF || cp in 0xFE70..0xFEFF || cp in 0x10800..0x10FFF || cp in 0x1E800..0x1EFFF

    private fun isCombiningMark(cp: Int): Boolean = when (Character.getType(cp)) {
        Character.NON_SPACING_MARK.toInt(), Character.COMBINING_SPACING_MARK.toInt(), Character.ENCLOSING_MARK.toInt() -> true
        else -> false
    }

    /** Rust's `char::is_alphanumeric`, which the classifier uses: Alphabetic, or any number category (Nd, Nl, No). */
    private fun isAlphanumeric(cp: Int): Boolean = Character.isAlphabetic(cp) || when (Character.getType(cp)) {
        Character.DECIMAL_DIGIT_NUMBER.toInt(), Character.LETTER_NUMBER.toInt(), Character.OTHER_NUMBER.toInt() -> true
        else -> false
    }

    /** Marks that draw nothing on their own: variation selectors, the grapheme joiner, Mongolian free variation selectors, Khmer's invisible vowels. */
    private fun drawsNothing(cp: Int): Boolean =
        cp in 0xFE00..0xFE0F || cp in 0xE0100..0xE01EF || cp == 0x034F || cp in 0x180B..0x180F || cp == 0x17B4 || cp == 0x17B5

    /** Letters (by category) that draw as blank space. */
    private val INVISIBLE_LETTERS = setOf(0x115F, 0x1160, 0x3164, 0xFFA0, 0x2800)

    private fun escape(cp: Int): String = when (cp) {
        '\r'.code -> "\\r"
        else -> "\\u{" + (if (cp > 0xFFFF) "%05X" else "%04X").format(cp) + "}"
    }
}
