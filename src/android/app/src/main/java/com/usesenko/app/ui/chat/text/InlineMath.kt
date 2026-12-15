package com.usesenko.app.ui.chat.text

import androidx.compose.ui.unit.TextUnit

/**
 * Inline LaTeX detection shared by the inline span builder, the KaTeX slot registry and the
 * paragraph splitter. All three must agree on what a `$…$` / `\(…\)` span is, or a slot is
 * registered for math that renders as text (or the other way round).
 */
internal object InlineMath {

    /** Inline content tags are this prefix plus the latex, so every distinct formula gets its own slot. */
    const val TAG_PREFIX = "katex_inline:"

    fun tagFor(latex: String): String = TAG_PREFIX + latex

    /**
     * Closing backtick of an inline code span opened before [from], or -1. Code never crosses a line
     * break (CommonMark), which also keeps a half-streamed backtick from pairing with one on a later line.
     */
    fun codeClose(text: String, from: Int): Int {
        for (k in from until text.length) {
            when (text[k]) {
                '`' -> return k
                '\n' -> return -1
            }
        }
        return -1
    }

    /**
     * Closing `$` of an inline math span opened before [from], or -1. Stops at a line break, skips
     * escapes, refuses `$$` (display math), and skips a `$` followed by a digit (Pandoc: that one opens
     * a price, as in "down $3.78 … was $336.08").
     */
    fun dollarClose(text: String, from: Int): Int {
        var k = from
        while (k < text.length) {
            val c = text[k]
            if (c == '\n') return -1
            if (c == '\\' && k + 1 < text.length) {
                k += 2
                continue
            }
            if (c == '$') {
                val next = text.getOrNull(k + 1)
                if (next == '$') return -1
                if (next == null || next !in '0'..'9') return k
            }
            k++
        }
        return -1
    }

    /** True when a `$` at [i] may open inline math: something follows that is neither `$` nor a space. */
    fun opensDollar(text: String, i: Int): Boolean {
        val next = text.getOrNull(i + 1) ?: return false
        return text[i] == '$' && next != '$' && next != ' '
    }

    private const val MATH_GLYPHS = "=+-*/<>≤≥≠∑∫∏√∞αβγθπφλμωΔΩ"

    /**
     * Whether a `$…$` body is math rather than prose dollars. LaTeX markup or an operator decides it;
     * otherwise currency (leading digit) and padded spans are prose, a short bare identifier (`x`, `pi`)
     * is math, and anything else longer than two characters is math (iOS looksLikeMath).
     */
    fun looksLikeMath(body: String): Boolean {
        if (body.isBlank()) return false
        if (body.any { it == '\\' || it == '{' || it == '}' || it == '^' || it == '_' || it in MATH_GLYPHS }) return true
        if (body[0].isDigit()) return false
        if (body.first().isWhitespace() || body.last().isWhitespace()) return false
        if (body.length <= 30 && body.all { it.isLetterOrDigit() }) return true
        return body.length > 2
    }

    /**
     * A `$` pair that straddles table column separators (`| $20|$ **3** |`) rather than a formula: an
     * unescaped `|` with whitespace beside it, or an odd number of unescaped pipes (norm and absolute
     * value bars come in pairs). iOS isTablePipeArtifact.
     */
    fun isTablePipeArtifact(body: String): Boolean {
        var bare = 0
        body.forEachIndexed { idx, c ->
            if (c != '|' || body.getOrNull(idx - 1) == '\\') return@forEachIndexed
            bare++
            if (body.getOrNull(idx - 1)?.isWhitespace() == true || body.getOrNull(idx + 1)?.isWhitespace() == true) return true
        }
        return bare % 2 == 1
    }

    /** A `$…$` body the renderer shows as math. */
    fun acceptsDollarBody(body: String): Boolean = looksLikeMath(body) && !isTablePipeArtifact(body)

    private val WIDE_MARKERS = listOf(
        "\\begin{", "\\\\", "\\frac", "\\sum", "\\int", "\\prod", "\\sqrt",
        "\\mathbf{", "\\mathbb{", "\\mathcal{", "\\overline", "\\underline", "\\binom",
    )

    /**
     * Inline math too big for a fixed-size inline placeholder (matrices, fractions, big operators,
     * long formulas). The paragraph splitter promotes it to its own display block.
     */
    fun isWide(latex: String): Boolean = latex.length > 30 || WIDE_MARKERS.any { latex.contains(it) }

    /**
     * Every inline formula in [text], in order, using the same delimiters as the span builder. A
     * rejected `$` span (currency) advances one character only, so its closing `$` can still open the
     * next span ("cost $5, and $x+y$").
     */
    fun collect(text: String): List<String> {
        val found = ArrayList<String>()
        var i = 0
        while (i < text.length) {
            val c = text[i]
            val next = text.getOrNull(i + 1)
            if (c == '\\' && next != null && next != '(' && next != '[') {
                i += 2
                continue
            }
            if (c == '\\' && next == '(') {
                val end = text.indexOf("\\)", i + 2)
                if (end != -1) {
                    found += text.substring(i + 2, end)
                    i = end + 2
                    continue
                }
            }
            if (opensDollar(text, i)) {
                val end = dollarClose(text, i + 1)
                if (end != -1 && acceptsDollarBody(text.substring(i + 1, end))) {
                    found += text.substring(i + 1, end)
                    i = end + 1
                    continue
                }
            }
            i++
        }
        return found
    }

    /**
     * Placeholder size (width, height) for an inline formula before KaTeX has measured it. Calibrated
     * on device: ~0.95 em per visible glyph (a TeX command counts as one, braces and spaces as none),
     * clamped to [1.5, 22] em; 1.7 em tall, 3.2 em for stacked operators, 4.5 em for environments and
     * line breaks. Generous on purpose: too big leaves whitespace, too small shrinks or clips.
     */
    fun estimateSize(latex: String, fontSize: TextUnit): Pair<TextUnit, TextUnit> {
        var glyphs = 0
        var i = 0
        while (i < latex.length) {
            val c = latex[i]
            when {
                c == '\\' && i + 1 < latex.length -> {
                    i++
                    while (i < latex.length && latex[i].isLetter()) i++
                    glyphs++
                }
                c == '{' || c == '}' || c == ' ' -> i++
                else -> { glyphs++; i++ }
            }
        }
        val widthEm = (glyphs.coerceAtLeast(1) * 0.95f).coerceIn(1.5f, 22f)
        val heightEm = when {
            latex.contains("\\begin{") || latex.contains("\\\\") -> 4.5f
            STACKED.any { latex.contains(it) } -> 3.2f
            else -> 1.7f
        }
        return (fontSize * widthEm) to (fontSize * heightEm)
    }

    private val STACKED = listOf("\\frac", "\\binom", "\\sum", "\\int", "\\prod", "\\sqrt[")

    /** Characters at the end of a streaming paragraph that are always re-parsed, never frozen. */
    private const val LIVE_TAIL_MARGIN = 256

    /**
     * Largest offset at which a streaming paragraph can be cut so that parsing the two halves and
     * joining them equals parsing the whole: just after a line break, with every construct that can span
     * lines (`**`, `__`, `~~`, a `[label](url` link) closed, outside escapes and closed code spans. The
     * last [LIVE_TAIL_MARGIN] characters are never considered. 0 when there is no such offset.
     */
    fun safeSplitOffset(text: String): Int {
        val limit = text.length - LIVE_TAIL_MARGIN
        if (limit <= 0) return 0
        var bold = false
        var underline = false
        var strike = false
        var inLabel = false
        var inUrl = false
        var safe = 0
        var i = 0
        while (i < limit) {
            val c = text[i]
            if (c == '\\' && i + 1 < text.length) {
                i += 2
                continue
            }
            if (c == '`') {
                // A closed code span's contents are literal (`a**b` is no bold toggle); an unclosed
                // backtick is a literal character for the parser too.
                val close = codeClose(text, i + 1)
                i = if (close == -1) i + 1 else close + 1
                continue
            }
            val next = text.getOrNull(i + 1)
            when {
                c == '~' && next == '~' -> { strike = !strike; i += 2 }
                c == '*' && next == '*' -> { bold = !bold; i += 2 }
                c == '_' && next == '_' -> { underline = !underline; i += 2 }
                inLabel && c == ']' && next == '(' -> { inLabel = false; inUrl = true; i += 2 }
                else -> {
                    when {
                        c == '[' -> inLabel = true
                        c == ']' && inLabel -> inLabel = false
                        c == ')' && inUrl -> inUrl = false
                        c == '\n' && !bold && !underline && !strike && !inLabel && !inUrl -> safe = i + 1
                    }
                    i++
                }
            }
        }
        return safe
    }
}
