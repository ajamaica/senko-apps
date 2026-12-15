package com.usesenko.app.ui.markdown

import com.usesenko.app.ui.markdown.MarkdownParser.Alignment
import com.usesenko.app.ui.markdown.MarkdownParser.Block
import com.usesenko.app.ui.markdown.MarkdownParser.ListItem
import java.net.URLDecoder

/** A cursor over preview-markdown lines; each shape is classified at most once. */
internal class MarkdownBlockReader(markdown: String) {
    private val lines = markdown.lines()
    private var cursor = 0
    private var classifiedAt = -1
    private var classified = Line("")
    private val current: Line get() {
        if (classifiedAt != cursor) {
            classified = Line(lines[cursor])
            classifiedAt = cursor
        }
        return classified
    }

    fun read(): List<Block> = buildList {
        while (cursor < lines.size) {
            val line = current
            val block = when {
                line.leading.startsWith("```") -> fence()
                line.divider -> consume(Block.ThematicBreak)
                line.heading != null -> line.heading!!.let {
                    consume(Block.Heading(it.groupValues[1].length, it.groupValues[2].trimEnd().removeSuffix("#").trimEnd()))
                }
                line.quote -> quote()
                cursor + 1 < lines.size && separator(lines[cursor + 1]) -> table()
                line.bullet != null -> bullets()
                line.numbered != null -> numbered()
                line.media != null -> line.media!!.let { consume(media(it.groupValues[1], it.groupValues[2])) }
                line.text.isBlank() -> { cursor++; null }
                else -> paragraph()
            }
            if (block != null) add(block)
        }
    }

    private fun consume(block: Block): Block = block.also { cursor++ }

    private fun fence(): Block {
        val language = current.leading.removePrefix("```").trim()
        val start = ++cursor
        while (cursor < lines.size && lines[cursor].trim() != "```") cursor++
        val code = lines.subList(start, cursor).joinToString("\n")
        if (cursor < lines.size) cursor++
        return Block.CodeBlock(language, code)
    }

    private fun quote(): Block {
        val body = buildList {
            while (cursor < lines.size && current.quote) {
                add(if (current.leading == ">") "" else current.leading.removePrefix("> "))
                cursor++
            }
        }.joinToString("\n")
        return Block.Blockquote(MarkdownBlockReader(body).read())
    }

    private fun table(): Block {
        val headers = cells(current.text)
        val alignments = cells(lines[cursor + 1]).map {
            when {
                it.startsWith(':') && it.endsWith(':') -> Alignment.CENTER
                it.endsWith(':') -> Alignment.RIGHT
                else -> Alignment.LEFT
            }
        }
        cursor += 2
        val rows = buildList {
            while (cursor < lines.size && lines[cursor].isNotBlank() && '|' in lines[cursor]) {
                add(cells(lines[cursor]))
                cursor++
            }
        }
        return Block.Table(headers, alignments, rows)
    }

    private fun bullets(): Block {
        val items = buildList {
            while (cursor < lines.size) {
                val match = current.bullet ?: break
                val raw = match.groupValues[1]
                val checked = when {
                    raw.startsWith("[x] ") || raw.startsWith("[X] ") -> true
                    raw.startsWith("[ ] ") -> false
                    else -> null
                }
                val content = StringBuilder(if (checked == null) raw else raw.substring(4))
                cursor++
                // Preview markdown folds indented nested markers with content into
                // the preceding item; only a bare marker terminates continuation.
                while (cursor < lines.size && current.text.startsWith("  ") && !bareBullet.matches(current.text)) {
                    content.append('\n').append(current.leading)
                    cursor++
                }
                add(ListItem(content.toString(), checked))
            }
        }
        return Block.BulletList(items)
    }

    private fun numbered(): Block {
        val start = current.numbered!!.groupValues[1].toIntOrNull() ?: 1
        val items = buildList {
            while (cursor < lines.size) {
                val match = current.numbered ?: break
                add(ListItem(match.groupValues[2]))
                cursor++
            }
        }
        return Block.NumberedList(start, items)
    }

    private fun paragraph(): Block {
        val start = cursor++
        while (cursor < lines.size && !current.breaksParagraph) cursor++
        return Block.Paragraph(lines.subList(start, cursor).joinToString("\n"))
    }

    private class Line(val text: String) {
        val leading by lazy(LazyThreadSafetyMode.NONE) { text.trimStart() }
        val heading by lazy(LazyThreadSafetyMode.NONE) { headingPattern.find(text) }
        val bullet by lazy(LazyThreadSafetyMode.NONE) { bulletPattern.find(text) }
        val numbered by lazy(LazyThreadSafetyMode.NONE) { numberPattern.find(text) }
        val media by lazy(LazyThreadSafetyMode.NONE) { mediaPattern.find(text) }
        val divider by lazy(LazyThreadSafetyMode.NONE) { dividerPattern.matches(text) }
        val quote: Boolean get() = leading == ">" || leading.startsWith("> ")
        // Paragraph interruption intentionally differs from block-start detection:
        // ## headings, bare >, and compact numbered markers can remain paragraph text.
        val breaksParagraph: Boolean get() = text.isBlank() || leading.startsWith("```") ||
            leading.startsWith("# ") || leading.startsWith("> ") || bulletPrefix.containsMatchIn(text) ||
            numberPrefix.containsMatchIn(text) || divider || media != null
    }

    private companion object {
        val headingPattern = Regex("""^(#{1,6})\s+(.+)$""")
        val bulletPattern = Regex("""^\s{0,3}[-*+]\s+(.*)$""")
        val numberPattern = Regex("""^\s{0,3}(\d{1,2})[.)\s]\s*(.*)$""")
        val mediaPattern = Regex("""^\s*!\[([^\]]*)\]\(([^)\s]+)\)\s*$""")
        val dividerPattern = Regex("""^\s{0,3}([-*_])\s*\1\s*\1(\s*\1)*\s*$""")
        val separatorCell = Regex("""^:?-+:?$""")
        val bareBullet = Regex("""^\s{0,3}[-*+]\s""")
        val bulletPrefix = Regex("""^\s{0,3}[-*+]\s+""")
        val numberPrefix = Regex("""^\s{0,3}\d{1,2}[.)\s]\s""")
        val videos = setOf("mp4", "mov", "m4v", "avi", "mkv", "webm")
        val audio = setOf("mp3", "m4a", "wav", "aac", "ogg", "flac")

        fun separator(text: String) =
            '-' in text && text.trim().split('|').filter(String::isNotBlank).all { separatorCell.matches(it.trim()) }

        fun media(alt: String, url: String): Block {
            val segment = url.substringAfterLast('/')
            val decoded = runCatching { URLDecoder.decode(segment, "UTF-8") }.getOrDefault(segment)
            return when (decoded.substringAfterLast('.', "").lowercase()) {
                in videos -> Block.Video(alt, url)
                in audio -> Block.Audio(alt, url)
                else -> Block.Image(alt, url)
            }
        }

        fun cells(line: String): List<String> {
            val text = line.trim().removePrefix("|").removeSuffix("|")
            val protectParentheses = "](" in text
            var enclosed = false
            var start = 0
            return buildList {
                for (index in text.indices) {
                    when (text[index]) {
                        '(' -> enclosed = true
                        ')' -> enclosed = false
                        '|' -> if (!protectParentheses || !enclosed) {
                            add(text.substring(start, index).trim())
                            start = index + 1
                        }
                    }
                }
                add(text.substring(start).trim())
            }
        }
    }
}
