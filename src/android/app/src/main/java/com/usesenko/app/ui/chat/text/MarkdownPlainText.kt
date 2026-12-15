package com.usesenko.app.ui.chat.text

/**
 * The two clipboard renderings of a reply's markdown: readable plain text (the default Copy and
 * "Copy as plain text") and a small HTML subset for paste-with-formatting (Gmail, Docs and Notes accept
 * sparse HTML). Line based, covering the syntax the chat produces; not a CommonMark renderer.
 */
internal object MarkdownPlainText {

    private val heading = Regex("^(#{1,6})\\s+(.*)$")
    private val bullet = Regex("^([-*+])\\s+(.*)$")
    private val numbered = Regex("^(\\d+)\\.\\s+(.*)$")
    private val rule = Regex("^(-{3,}|\\*{3,}|_{3,})$")
    private val tableSeparator = Regex("^\\|?\\s*:?-{3,}.*$")
    private val fenceMarker = Regex("^(```|~~~)(.*)$")

    private fun isFenceToggle(trimmed: String) = trimmed.startsWith("```") || trimmed.startsWith("~~~")

    /**
     * Markers removed, reading order kept: emphasis and code unwrapped, links and images reduced to
     * their text, heading/quote/list markers dropped (bullets become "• ", numbers stay), rules become an
     * empty line, table separator rows vanish while cell rows stay. Fenced code is kept verbatim.
     */
    fun toPlain(markdown: String): String {
        val out = StringBuilder()
        var inFence = false
        for (line in markdown.lines()) {
            val t = line.trimStart()
            if (isFenceToggle(t)) {
                inFence = !inFence
                continue
            }
            val text: String? = when {
                inFence -> line
                heading.find(t) != null -> stripInline(heading.find(t)!!.groupValues[2])
                t.startsWith(">") -> stripInline(t.removePrefix(">").trimStart())
                bullet.find(t) != null -> "• " + stripInline(bullet.find(t)!!.groupValues[2])
                numbered.find(t) != null -> numbered.find(t)!!.let { it.groupValues[1] + ". " + stripInline(it.groupValues[2]) }
                rule.matches(t) -> ""
                tableSeparator.matches(t) && t.contains('-') -> null
                else -> stripInline(line)
            }
            if (text != null) out.append(text).append('\n')
        }
        return out.toString().trimEnd('\n')
    }

    /** Inline marker removal, in order: images, links, code, then the emphasis forms longest first. */
    private val inlineStrips: List<Regex> = listOf(
        Regex("!\\[([^\\]]*)\\]\\([^)]*\\)"),
        Regex("\\[([^\\]]+)\\]\\(([^)]+)\\)"),
        Regex("`([^`]+)`"),
        Regex("\\*\\*\\*(.+?)\\*\\*\\*"),
        Regex("___(.+?)___"),
        Regex("\\*\\*(.+?)\\*\\*"),
        Regex("__(.+?)__"),
        Regex("(?<!\\*)\\*(?!\\*)([^*\\n]+)\\*"),
        Regex("(?<!_)_(?!_)([^_\\n]+)_"),
        Regex("~~(.+?)~~"),
    )

    private fun stripInline(s: String): String = inlineStrips.fold(s) { acc, re -> re.replace(acc, "$1") }

    /** Paragraphs, h1–h6, quotes, rules, ul/ol lists and fenced code (with a language class). */
    fun toHtml(markdown: String): String {
        val html = StringBuilder("<html><body>")
        var openList: String? = null
        fun closeList() {
            openList?.let { html.append("</").append(it).append('>') }
            openList = null
        }
        fun item(kind: String, body: String) {
            if (openList != kind) {
                closeList()
                html.append('<').append(kind).append('>')
                openList = kind
            }
            html.append("<li>").append(inlineHtml(body)).append("</li>")
        }
        var fence: StringBuilder? = null
        var fenceLanguage: String? = null
        for (line in markdown.lines()) {
            val t = line.trimStart()
            val marker = fenceMarker.find(t)
            val code = fence
            when {
                marker != null && code == null -> {
                    closeList()
                    fence = StringBuilder()
                    fenceLanguage = marker.groupValues[2].trim().ifEmpty { null }
                }
                marker != null && code != null -> {
                    html.append("<pre><code")
                    fenceLanguage?.let { html.append(" class=\"language-").append(escape(it)).append('"') }
                    html.append('>').append(escape(code.toString().trimEnd('\n'))).append("</code></pre>")
                    fence = null
                }
                code != null -> code.append(line).append('\n')
                t.isEmpty() -> closeList()
                heading.find(t) != null -> {
                    closeList()
                    val m = heading.find(t)!!
                    val level = m.groupValues[1].length
                    html.append("<h").append(level).append('>').append(inlineHtml(m.groupValues[2])).append("</h").append(level).append('>')
                }
                t.startsWith(">") -> {
                    closeList()
                    html.append("<blockquote>").append(inlineHtml(t.removePrefix(">").trimStart())).append("</blockquote>")
                }
                rule.matches(t) -> {
                    closeList()
                    html.append("<hr/>")
                }
                bullet.find(t) != null -> item("ul", bullet.find(t)!!.groupValues[2])
                numbered.find(t) != null -> item("ol", numbered.find(t)!!.groupValues[2])
                else -> {
                    closeList()
                    html.append("<p>").append(inlineHtml(line)).append("</p>")
                }
            }
        }
        closeList()
        fence?.takeIf { it.isNotEmpty() }?.let { html.append("<pre><code>").append(escape(it.toString().trimEnd('\n'))).append("</code></pre>") }
        return html.append("</body></html>").toString()
    }

    /** Stand-in for a code span while the rest of the line is escaped and converted. */
    private const val CODE_MARK = "\u0000CODE\u0000"
    private val codeSpan = Regex("`([^`]+)`")
    private val codeMark = Regex("$CODE_MARK(\\d+)$CODE_MARK")
    private val image = Regex("!\\[([^\\]]*)\\]\\(([^)]+)\\)")
    private val link = Regex("\\[([^\\]]+)\\]\\(([^)]+)\\)")
    private val emphasis: List<Pair<Regex, String>> = listOf(
        Regex("\\*\\*\\*(.+?)\\*\\*\\*") to "<strong><em>$1</em></strong>",
        Regex("___(.+?)___") to "<strong><em>$1</em></strong>",
        Regex("\\*\\*(.+?)\\*\\*") to "<strong>$1</strong>",
        Regex("__(.+?)__") to "<strong>$1</strong>",
        Regex("(?<!\\*)\\*(?!\\*)([^*\\n]+)\\*") to "<em>$1</em>",
        Regex("(?<!_)_(?!_)([^_\\n]+)_") to "<em>$1</em>",
        Regex("~~(.+?)~~") to "<del>$1</del>",
    )

    /** Code spans are set aside first so their contents are neither converted nor escaped twice. */
    private fun inlineHtml(s: String): String {
        val codes = ArrayList<String>()
        var work = codeSpan.replace(s) { m ->
            codes += m.groupValues[1]
            CODE_MARK + (codes.size - 1) + CODE_MARK
        }
        work = escape(work)
        work = image.replace(work) { m -> "<img alt=\"${m.groupValues[1]}\" src=\"${m.groupValues[2]}\"/>" }
        work = link.replace(work) { m -> "<a href=\"${m.groupValues[2]}\">${m.groupValues[1]}</a>" }
        for ((re, replacement) in emphasis) work = re.replace(work, replacement)
        return codeMark.replace(work) { m -> "<code>${escape(codes[m.groupValues[1].toInt()])}</code>" }
    }

    private fun escape(s: String): String =
        s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")
}
