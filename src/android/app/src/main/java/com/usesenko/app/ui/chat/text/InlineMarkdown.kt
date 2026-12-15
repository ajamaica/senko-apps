package com.usesenko.app.ui.chat.text

import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withStyle

/**
 * Inline markdown → [AnnotatedString]: emphasis, strike, inline code, links, image alt text and inline
 * math slots.
 *
 * The scanner looks at one position at a time and asks each rule, in order, whether its opener is there.
 * The first rule whose opener matches owns the position: it either emits its construct or, when the
 * construct does not close, emits the single opener character as text. It never hands the position to
 * a later rule. Inside emphasis a smaller rule set applies ([nestedRules]): no emphasis within emphasis,
 * no image syntax, and strike-through text is not parsed further.
 *
 * Annotations the renderer reads: `url` (link target) over a link label, and `inline_code` over code
 * contents (excluding the thin-space pads, so a wrapped span never paints onto the previous line).
 */
internal object InlineMarkdown {

    const val URL_TAG = "url"
    const val INLINE_CODE_TAG = "inline_code"

    /** Thin space padding each side of an inline code span. */
    private const val CODE_PAD = " "

    /**
     * [autolink] makes bare `http(s)://` URLs links, taken from the source before any other rule can
     * change them (a `_x_` inside a URL is not emphasis). Off for the characterisation seam, on where
     * replies are drawn.
     */
    fun parse(text: String, colors: MarkdownColors, autolink: Boolean = false): AnnotatedString =
        buildAnnotatedString { Emitter(this, colors, autolink).emit(text, topRules) }

    private class Emitter(val out: AnnotatedString.Builder, val colors: MarkdownColors, val autolink: Boolean = false)

    /** A rule claims position [i] of [s] when it returns the index to continue from, or -1 to pass. */
    private fun interface Rule {
        fun Emitter.claim(s: String, i: Int): Int
    }

    private fun Emitter.emit(s: String, rules: List<Rule>) {
        var i = 0
        while (i < s.length) {
            var next = -1
            for (rule in rules) {
                next = with(rule) { claim(s, i) }
                if (next != -1) break
            }
            if (next == -1) {
                out.append(s[i])
                next = i + 1
            }
            i = next
        }
    }

    /** Emits the character at [i] as plain text and moves on: an opener that never closed. */
    private fun Emitter.literal(s: String, i: Int): Int {
        out.append(s[i])
        return i + 1
    }

    private val parenMath = Rule { s, i ->
        if (!s.startsWith("\\(", i)) return@Rule -1
        val end = s.indexOf("\\)", i + 2)
        if (end == -1) return@Rule literal(s, i)
        val latex = s.substring(i + 2, end)
        out.appendInlineContent(InlineMath.tagFor(latex), latex)
        end + 2
    }

    private val escape = Rule { s, i ->
        if (s[i] != '\\' || i + 1 >= s.length) return@Rule -1
        out.append(s[i + 1])
        i + 2
    }

    private val dollarMath = Rule { s, i ->
        if (!InlineMath.opensDollar(s, i)) return@Rule -1
        val end = InlineMath.dollarClose(s, i + 1)
        val latex = if (end == -1) null else s.substring(i + 1, end)
        if (latex == null || !InlineMath.acceptsDollarBody(latex)) return@Rule literal(s, i)
        out.appendInlineContent(InlineMath.tagFor(latex), latex)
        end + 1
    }

    private val fenceRun = Rule { s, i ->
        if (!s.startsWith("```", i)) return@Rule -1
        out.append("```")
        i + 3
    }

    private val code = Rule { s, i ->
        if (s[i] != '`') return@Rule -1
        val end = InlineMath.codeClose(s, i + 1)
        if (end == -1) return@Rule literal(s, i)
        val style = SpanStyle(fontFamily = FontFamily.Monospace, color = colors.inlineCodeText)
        out.withStyle(style) { append(CODE_PAD) }
        val start = out.length
        out.withStyle(style) { append(s.substring(i + 1, end)) }
        val stop = out.length
        out.withStyle(style) { append(CODE_PAD) }
        out.addStringAnnotation(INLINE_CODE_TAG, "", start, stop)
        end + 1
    }

    /** `[label](url)`: the label is plain text in link colour, underlined, carrying the url. */
    private fun Emitter.link(s: String, i: Int): Int {
        val close = s.indexOf(']', i + 1)
        val paren = if (close != -1 && s.getOrNull(close + 1) == '(') s.indexOf(')', close + 2) else -1
        if (paren == -1) return literal(s, i)
        val start = out.length
        out.withStyle(SpanStyle(color = colors.link, textDecoration = TextDecoration.Underline)) {
            append(s.substring(i + 1, close))
        }
        out.addStringAnnotation(URL_TAG, s.substring(close + 2, paren).trim(), start, out.length)
        return paren + 1
    }

    /** A `[` straight after `!` is the remains of an image that did not parse, never a link. */
    private val topLink = Rule { s, i ->
        if (s[i] != '[' || s.startsWith("![", i - 1)) -1 else link(s, i)
    }

    private val nestedLink = Rule { s, i -> if (s[i] != '[') -1 else link(s, i) }

    /** `![alt](url)` shows as `[alt]` in link colour; images render as blocks only on their own line. */
    private val image = Rule { s, i ->
        if (!s.startsWith("![", i)) return@Rule -1
        val close = s.indexOf(']', i + 2)
        val paren = if (close != -1 && s.getOrNull(close + 1) == '(') s.indexOf(')', close + 2) else -1
        if (paren == -1) return@Rule literal(s, i)
        val alt = s.substring(i + 2, close).ifEmpty { "image" }
        out.withStyle(SpanStyle(color = colors.link)) { append("[$alt]") }
        paren + 1
    }

    /** A symmetric delimiter run ([marker] … [marker]) whose contents are parsed with [nestedRules]. */
    private fun wrap(marker: String, style: SpanStyle) = Rule { s, i ->
        if (!s.startsWith(marker, i)) return@Rule -1
        val end = s.indexOf(marker, i + marker.length)
        if (end == -1) return@Rule literal(s, i)
        out.withStyle(style) { emit(s.substring(i + marker.length, end), nestedRules) }
        end + marker.length
    }

    /** Strike-through inside emphasis: its contents are taken as they are. */
    private val nestedStrike = Rule { s, i ->
        if (!s.startsWith("~~", i)) return@Rule -1
        val end = s.indexOf("~~", i + 2)
        if (end == -1) return@Rule literal(s, i)
        out.withStyle(SpanStyle(textDecoration = TextDecoration.LineThrough)) { append(s.substring(i + 2, end)) }
        end + 2
    }

    /** `*x*` / `_x_`: a lone delimiter not followed by itself or a space, closed by the next same delimiter. */
    private val italic = Rule { s, i ->
        val d = s[i]
        val next = s.getOrNull(i + 1)
        if ((d != '*' && d != '_') || next == null || next == d || next == ' ') return@Rule -1
        val end = s.indexOf(d, i + 1)
        if (end <= i + 1) return@Rule literal(s, i)
        out.withStyle(SpanStyle(fontStyle = FontStyle.Italic)) { emit(s.substring(i + 1, end), nestedRules) }
        end + 1
    }

    private val urlBody = Regex("""https?://[^\s<>"`]+""", RegexOption.IGNORE_CASE)

    /**
     * A bare `http(s)://` URL at a word start, as written: the link target is the source text, so no
     * later rule can rewrite it. Sentence punctuation after it, and a closing bracket it doesn't open,
     * stay outside.
     */
    private val bareLink = Rule { s, i ->
        if (!autolink || (s[i] != 'h' && s[i] != 'H') || (i > 0 && s[i - 1].isLetterOrDigit())) return@Rule -1
        val match = urlBody.matchAt(s, i) ?: return@Rule -1
        val url = match.value.substring(0, trimmedUrlLength(match.value))
        if (url.length <= url.indexOf("://") + 3) return@Rule -1
        val start = out.length
        out.withStyle(SpanStyle(color = colors.link, textDecoration = TextDecoration.Underline)) { append(url) }
        out.addStringAnnotation(URL_TAG, url, start, out.length)
        i + url.length
    }

    private val closers = mapOf(')' to '(', ']' to '[', '}' to '{')

    /** The URL's length without trailing sentence punctuation or a closing bracket it doesn't open. */
    internal fun trimmedUrlLength(url: String): Int {
        var end = url.length
        while (end > 0) {
            val c = url[end - 1]
            val opener = closers[c]
            val unmatched = opener != null && url.subSequence(0, end).count { it == opener } < url.subSequence(0, end).count { it == c }
            if (c in ".,;:!?'\"*_" || unmatched) end-- else break
        }
        return end
    }

    private val bold = SpanStyle(fontWeight = FontWeight.Bold)

    private val topRules: List<Rule> = listOf(
        bareLink,
        parenMath,
        escape,
        image,
        wrap("***", SpanStyle(fontWeight = FontWeight.Bold, fontStyle = FontStyle.Italic)),
        wrap("**", bold),
        wrap("__", bold),
        wrap("~~", SpanStyle(textDecoration = TextDecoration.LineThrough)),
        fenceRun,
        dollarMath,
        code,
        topLink,
        italic,
    )

    private val nestedRules: List<Rule> = listOf(bareLink, parenMath, dollarMath, escape, fenceRun, code, nestedStrike, nestedLink)
}
