package com.usesenko.app.ui.chat.text

import com.usesenko.app.ui.chat.blocks.RichBlockRegistry

/**
 * Markdown → [MdBlock]s for the chat transcript.
 *
 * Line oriented: each line (left-trimmed) is classified by the first matching shape in [Run.step] and
 * the matching reader consumes as many lines as its block takes. Paragraph text is then split once
 * more, so video/audio links and wide inline math stand on their own lines.
 *
 * [pulse] runs every [PULSE_EVERY] lines (and inside block quotes); the streaming caller passes a
 * cancellation check so a superseded parse stops early.
 *
 * Known defect kept from the previous parser: a line that starts with `#` but is not a heading
 * (`#tag`) is neither a heading nor accepted by the paragraph reader, so nothing consumes it and the
 * loop never advances. Only [pulse] can end such a parse. Pinned by MarkdownParseCharacterisationTest.
 */
internal object MarkdownBlockParser {

    private const val PULSE_EVERY = 64

    fun parse(content: String, pulse: () -> Unit = {}): List<MdBlock> =
        Run(RichBlockRegistry.repairFences(content).lines(), pulse).blocks()

    private class Run(private val lines: List<String>, private val pulse: () -> Unit) {
        private var at = 0
        private val out = ArrayList<MdBlock>()

        fun blocks(): List<MdBlock> {
            var sincePulse = 0
            while (at < lines.size) {
                if (sincePulse >= PULSE_EVERY) {
                    pulse()
                    sincePulse = 0
                }
                sincePulse++
                step(lines[at], lines[at].trimStart())
            }
            return out
        }

        private fun step(line: String, t: String) {
            when {
                t.startsWith("$$") -> dollarDisplay(line, t)
                t.startsWith("\\[") -> bracketDisplay(line, t)
                t.startsWith("```") -> fence(line, t)
                LineShapes.isHeading(t) -> heading(line, t)
                LineShapes.isRule(t) -> { out += MdBlock.HorizontalRule(line); at++ }
                LineShapes.isMediaLine(t) -> media(line, t)
                tableStartsAt(at) -> table()
                LineShapes.isQuote(t) -> quote()
                LineShapes.isTask(t) -> tasks()
                LineShapes.isBullet(t) -> list(ordered = false, first = line)
                LineShapes.isNumbered(t) -> list(ordered = true, first = line)
                t.isEmpty() -> at++
                else -> paragraph()
            }
        }

        private fun tableStartsAt(i: Int): Boolean =
            lines[i].trimStart().contains('|') && i + 1 < lines.size && LineShapes.isTableSeparator(lines[i + 1].trim())

        /** `$$ … $$` on one line, or opened here and closed by a plausible later `$$`. */
        private fun dollarDisplay(line: String, t: String) {
            val rest = t.removePrefix("$$")
            val sameLine = rest.indexOf("$$")
            if (sameLine >= 0) {
                out += MdBlock.MathDisplay(line, rest.substring(0, sameLine).trim())
                at++
                return
            }
            val closer = displayCloser(at + 1)
            if (closer == null) {
                // An unclosed `$$` is the text the user typed.
                out += MdBlock.Paragraph(line)
                at++
                return
            }
            val raw = mutableListOf(line)
            val body = mutableListOf<String>()
            if (rest.isNotEmpty()) body += rest
            for (j in at + 1 until closer) {
                raw += lines[j]
                body += lines[j]
            }
            val last = lines[closer]
            raw += last
            last.substring(0, last.indexOf("$$")).takeIf { it.isNotEmpty() }?.let { body += it }
            out += MdBlock.MathDisplay(raw.joinToString("\n"), body.joinToString("\n").trim())
            at = closer + 1
        }

        /**
         * Index of the line closing a `$$` opened before [from], or null. A blank line or a fence ends the
         * search (the `$$` was prose, or the candidate closer lives in code). A closer alone on its line,
         * or an empty body, is accepted; a mid-line closer only when the body has LaTeX markup.
         */
        private fun displayCloser(from: Int): Int? {
            val body = StringBuilder()
            for (j in from until lines.size) {
                val l = lines[j]
                val t = l.trimStart()
                if (t.startsWith("```") || t.startsWith("~~~") || t.isBlank()) return null
                val close = l.indexOf("$$")
                if (close < 0) {
                    body.append(l).append('\n')
                    continue
                }
                body.append(l, 0, close)
                return when {
                    t == "$$" || body.isBlank() -> j
                    body.any { it == '\\' || it == '^' || it == '_' || it == '{' || it == '}' } -> j
                    else -> null
                }
            }
            return null
        }

        /** `\[ … \]`, closed on the same line or by the first later line containing `\]` (or the end). */
        private fun bracketDisplay(line: String, t: String) {
            val rest = t.removePrefix("\\[")
            val sameLine = rest.indexOf("\\]")
            if (sameLine >= 0) {
                out += MdBlock.MathDisplay(line, rest.substring(0, sameLine).trim())
                at++
                return
            }
            val raw = mutableListOf(line)
            val body = mutableListOf<String>()
            if (rest.isNotEmpty()) body += rest
            at++
            while (at < lines.size) {
                val l = lines[at++]
                raw += l
                val close = l.indexOf("\\]")
                if (close >= 0) {
                    l.substring(0, close).takeIf { it.isNotEmpty() }?.let { body += it }
                    break
                }
                body += l
            }
            out += MdBlock.MathDisplay(raw.joinToString("\n"), body.joinToString("\n").trim())
        }

        /** A ``` fence up to the next line that starts with ``` (consumed), or to the end of input. */
        private fun fence(line: String, t: String) {
            val raw = mutableListOf(line)
            val code = mutableListOf<String>()
            at++
            while (at < lines.size) {
                val l = lines[at++]
                raw += l
                if (l.trimStart().startsWith("```")) break
                code += l
            }
            out += MdBlock.CodeBlock(raw.joinToString("\n"), t.removePrefix("```").trim(), code.joinToString("\n"))
        }

        private fun heading(line: String, t: String) {
            val level = t.takeWhile { it == '#' }.length.coerceAtMost(6)
            out += MdBlock.Heading(line, level, t.drop(level).trimStart())
            at++
        }

        private fun media(line: String, t: String) {
            LineShapes.mediaParts(t)?.let { (alt, url) ->
                val block = MediaKind.blockFor(line, alt, url)
                android.util.Log.d("MdStream", "media match: alt=${alt.length}ch url=${com.usesenko.app.util.SecretRedaction.address(url)} -> ${block::class.simpleName}")
                out += block
            }
            at++
        }

        private fun table() {
            val rows = mutableListOf<String>()
            while (at < lines.size && (lines[at].contains('|') || LineShapes.isTableSeparator(lines[at].trim()))) {
                rows += lines[at++]
            }
            val cells = rows.map { it.trim() }.filterNot(LineShapes::isTableSeparator).map { row ->
                row.removePrefix("|").removeSuffix("|").split("|").map(String::trim)
            }
            out += MdBlock.Table(rows.joinToString("\n"), cells.firstOrNull().orEmpty(), cells.drop(1))
        }

        private fun quote() {
            val raw = mutableListOf<String>()
            val inner = mutableListOf<String>()
            while (at < lines.size && LineShapes.isQuote(lines[at].trimStart())) {
                val l = lines[at++]
                raw += l
                inner += l.trimStart().removePrefix(">").removePrefix(" ")
            }
            out += MdBlock.BlockQuote(raw.joinToString("\n"), parse(inner.joinToString("\n"), pulse))
        }

        private fun tasks() {
            val raw = mutableListOf<String>()
            val items = mutableListOf<MdTaskItem>()
            while (at < lines.size && LineShapes.isTask(lines[at].trimStart())) {
                val l = lines[at++]
                val t = l.trimStart()
                raw += l
                items += MdTaskItem(t.contains("[x]", ignoreCase = true), LineShapes.stripTaskMarker(t))
            }
            out += MdBlock.TaskList(raw.joinToString("\n"), items)
        }

        /**
         * Consecutive items at the first item's indentation. Blank lines do not end the list; a deeper
         * line (nested item or continuation) is folded into the previous item's text; a shallower or equal
         * line that is not an item ends it.
         */
        private fun list(ordered: Boolean, first: String) {
            val isItem: (String) -> Boolean = if (ordered) LineShapes::isNumbered else LineShapes::isBullet
            val baseIndent = first.indentWidth()
            val raw = mutableListOf<String>()
            val items = mutableListOf<MdListItem>()
            while (at < lines.size) {
                val l = lines[at]
                val t = l.trimStart()
                if (t.isNotEmpty()) {
                    val deeper = l.indentWidth() > baseIndent
                    if (!deeper && !isItem(t)) break
                    if (deeper) {
                        items.lastOrNull()?.let { items[items.lastIndex] = it.copy(text = it.text + "\n" + t) }
                    } else {
                        raw += l
                        items += MdListItem(if (ordered) LineShapes.stripNumber(t) else LineShapes.stripBullet(t))
                    }
                }
                at++
            }
            val text = raw.joinToString("\n")
            out += if (ordered) {
                MdBlock.OrderedList(text, items, LineShapes.leadingNumber(first.trimStart()) ?: 1)
            } else {
                MdBlock.UnorderedList(text, items)
            }
        }

        private fun paragraph() {
            val taken = mutableListOf<String>()
            while (at < lines.size && !endsParagraph(at)) taken += lines[at++]
            val text = taken.joinToString("\n")
            if (text.isBlank()) return
            for (part in ParagraphSplitter.splitMedia(text)) {
                if (part is MdBlock.Paragraph) out += ParagraphSplitter.splitWideMath(part.raw) else out += part
            }
        }

        private fun endsParagraph(i: Int): Boolean {
            val t = lines[i].trimStart()
            return t.isEmpty() || t.startsWith("#") || t.startsWith("```") || LineShapes.isQuote(t) ||
                LineShapes.isRule(t) || LineShapes.isBullet(t) || LineShapes.isNumbered(t) ||
                LineShapes.isMediaLine(t) || tableStartsAt(i)
        }

        private fun String.indentWidth(): Int = length - trimStart().length
    }
}

/** The line shapes the block parser recognises, on left-trimmed lines. */
internal object LineShapes {
    private val rule = Regex("^[-*_]{3,}\\s*$")
    private val mediaLine = Regex("^!\\[.*]\\(.*\\)\\s*$")
    private val mediaParts = Regex("^!\\[(.*)\\]\\((.*)\\)")
    private val tableSeparator = Regex("^\\|?[\\s\\-:|]+\\|?$")
    private val task = Regex("^[-*+]\\s+\\[[ xX]\\]\\s+.*")
    private val taskMarker = Regex("^[-*+]\\s+\\[[ xX]\\]\\s+")
    private val bullet = Regex("^[-*+]\\s+.*")
    private val bulletMarker = Regex("^[-*+]\\s+")
    private val numbered = Regex("^\\d+[.)\\s]+.*")
    private val numberMarker = Regex("^\\d+[.)\\s]+")
    private val leadingDigits = Regex("^(\\d+)")

    /** `#` … `######` then a space, or a lone `#`. More than six hashes still make a level-6 heading. */
    fun isHeading(t: String): Boolean {
        val hashes = t.takeWhile { it == '#' }.length
        return hashes > 0 && (t.length == 1 || (hashes < t.length && t[hashes] == ' '))
    }

    fun isRule(t: String) = t.matches(rule)
    fun isMediaLine(t: String) = t.matches(mediaLine)
    fun isTableSeparator(trimmed: String) = trimmed.matches(tableSeparator)
    fun isTask(t: String) = t.matches(task)
    fun isBullet(t: String) = t.matches(bullet)
    fun isNumbered(t: String) = t.matches(numbered)

    /** Strict CommonMark quote: `>` followed by a space, a tab or nothing (`>5`, `>=` are prose). */
    fun isQuote(t: String) = t.startsWith(">") && (t.length == 1 || t[1] == ' ' || t[1] == '\t')

    fun mediaParts(t: String): Pair<String, String>? = mediaParts.find(t)?.let { it.groupValues[1] to it.groupValues[2] }
    fun stripTaskMarker(t: String) = t.replaceFirst(taskMarker, "")
    fun stripBullet(t: String) = t.replaceFirst(bulletMarker, "")
    fun stripNumber(t: String) = t.replaceFirst(numberMarker, "")
    fun leadingNumber(t: String): Int? = leadingDigits.find(t)?.groupValues?.get(1)?.toIntOrNull()
}

/** How a media link renders, decided by the extension of its (URL-decoded) last path segment. */
internal object MediaKind {
    private val video = setOf("mp4", "mov", "m4v", "avi", "mkv", "webm")
    private val audio = setOf("mp3", "m4a", "wav", "aac", "ogg", "flac")

    fun extension(url: String): String {
        val segment = url.substringAfterLast('/')
        val decoded = runCatching { java.net.URLDecoder.decode(segment, "UTF-8") }.getOrDefault(segment)
        return decoded.substringAfterLast('.', "").lowercase()
    }

    fun isPlayable(url: String): Boolean = extension(url).let { it in video || it in audio }

    fun blockFor(raw: String, alt: String, url: String): MdBlock = when (extension(url)) {
        in video -> MdBlock.Video(raw, alt, url)
        in audio -> MdBlock.Audio(raw, alt, url)
        else -> MdBlock.Image(raw, alt, url)
    }
}

/** Second pass over paragraph text: pull out what cannot render inline. */
internal object ParagraphSplitter {
    private val inlineMedia = Regex("""!\[([^\]\n]*)]\(([^)\s]+)\)""")
    private val padding = charArrayOf('\n', ' ', '\t')

    /**
     * `![alt](x.mp4)` / `.mp3` inside prose becomes its own Video/Audio block (a preview card); the text
     * around it stays paragraphs. Image links stay inline. Without any playable link the paragraph is
     * returned untouched.
     */
    fun splitMedia(text: String): List<MdBlock> {
        val links = inlineMedia.findAll(text).filter { MediaKind.isPlayable(it.groupValues[2]) }.toList()
        if (links.isEmpty()) return listOf(MdBlock.Paragraph(text))
        val parts = ArrayList<MdBlock>()
        var from = 0
        for (m in links) {
            addTrimmed(parts, text.substring(from, m.range.first))
            parts += MediaKind.blockFor(m.value, m.groupValues[1], m.groupValues[2])
            from = m.range.last + 1
        }
        addTrimmed(parts, text.substring(from))
        return parts
    }

    /**
     * Wide inline math (see [InlineMath.isWide]) becomes a display block of its own, because an inline
     * placeholder has a fixed size. Same delimiters and escapes as the inline parser.
     */
    fun splitWideMath(text: String): List<MdBlock> {
        if (!text.contains('\\') && !text.contains('$')) return listOf(MdBlock.Paragraph(text))
        val spans = ArrayList<Triple<Int, Int, String>>()
        var i = 0
        while (i < text.length) {
            val c = text[i]
            val next = text.getOrNull(i + 1)
            if (c == '\\' && next != null && next != '(' && next != '[') {
                i += 2
                continue
            }
            var end = -1
            var latex: String? = null
            if (c == '\\' && next == '(') {
                val close = text.indexOf("\\)", i + 2)
                if (close != -1) {
                    end = close + 2
                    latex = text.substring(i + 2, close)
                }
            } else if (c == '$' && next != null && next != '$' && next != ' ') {
                val close = InlineMath.dollarClose(text, i + 1)
                if (close != -1) {
                    end = close + 1
                    latex = text.substring(i + 1, close)
                }
            }
            if (latex == null) {
                i++
                continue
            }
            if (InlineMath.looksLikeMath(latex) && InlineMath.isWide(latex)) spans += Triple(i, end, latex)
            i = end
        }
        if (spans.isEmpty()) return listOf(MdBlock.Paragraph(text))
        val parts = ArrayList<MdBlock>()
        var from = 0
        for ((start, end, latex) in spans) {
            addTrimmed(parts, text.substring(from, start))
            parts += MdBlock.MathDisplay(text.substring(start, end), latex)
            from = end
        }
        addTrimmed(parts, text.substring(from))
        return parts
    }

    private fun addTrimmed(parts: MutableList<MdBlock>, piece: String) {
        val trimmed = piece.trim(*padding)
        if (trimmed.isNotBlank()) parts += MdBlock.Paragraph(trimmed)
    }
}
