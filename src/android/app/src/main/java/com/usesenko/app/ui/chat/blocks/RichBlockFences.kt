package com.usesenko.app.ui.chat.blocks

/**
 * Rewrites rich-block fences a model wrote on one line (```` ```score {…}``` ````, which markdown reads as inline
 * code) or with the closing fence glued to the JSON into proper fenced blocks, only for registered fence
 * languages and only outside other fenced code. Idempotent. Contract: src/shared/blocks/README.md ("Fence repair").
 */
object RichBlockFences {
    private val WORD = Regex("""[^\s{\[]*""")

    fun repair(text: String, languages: Set<String>): String {
        if (!text.contains("```")) return text
        val out = ArrayList<String>()
        var other: String? = null // marker of an open fence of another language
        var rich = false // inside an open registered fence
        for (line in text.split('\n')) {
            val body = line.trimStart()
            val indent = line.substring(0, line.length - body.length)
            val open = other
            if (open != null) {
                val t = body.trimEnd()
                if (t.length >= open.length && t.all { it == open[0] }) other = null
                out.add(line)
                continue
            }
            if (rich) {
                val t = body.trimEnd()
                if (t.startsWith("```") && t.all { it == '`' }) {
                    rich = false
                    out.add(line)
                } else if (t.endsWith("```")) {
                    out.add(indent + t.dropLast(3).trimEnd())
                    out.add("$indent```")
                    rich = false
                } else {
                    out.add(line)
                }
                continue
            }
            val marker = fenceMarker(body)
            if (marker == null) {
                out.add(line)
                continue
            }
            val info = body.substring(marker.length).trim()
            val word = WORD.find(info)?.value.orEmpty()
            if (marker[0] != '`' || word.lowercase() !in languages) {
                // As in CommonMark, a backtick line whose info string has a backtick is text, not a fence.
                if (!(marker[0] == '`' && '`' in info)) other = marker
                out.add(line)
                continue
            }
            val rest = info.substring(word.length).trim()
            when {
                rest.isEmpty() -> { out.add(line); rich = true }
                rest.endsWith("```") && rest.length > 3 -> {
                    out.add("$indent```$word")
                    out.add(indent + rest.dropLast(3).trimEnd())
                    out.add("$indent```")
                }
                rest[0] == '{' || rest[0] == '[' -> {
                    out.add("$indent```$word")
                    out.add(indent + rest)
                    rich = true
                }
                else -> { out.add(line); rich = true }
            }
        }
        return out.joinToString("\n")
    }

    /** A run of 3 or more backticks or tildes at the start of [s], or null. */
    private fun fenceMarker(s: String): String? {
        val c = s.firstOrNull() ?: return null
        if (c != '`' && c != '~') return null
        val n = s.takeWhile { it == c }.length
        return if (n >= 3) s.substring(0, n) else null
    }
}
