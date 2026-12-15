package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.ParsedSkill

/** The existing SKILL.md frontmatter dialect; intentionally not a general YAML parser. */
internal object SkillDocumentCodec {
    fun decode(content: String): ParsedSkill? {
        val text = content.trimStart()
        if (!text.startsWith("---")) return null
        val lines = text.lineSequence().iterator()
        lines.next() // The historical opening check accepts any line starting with "---".
        val header = mutableListOf<String>()
        var closed = false
        while (lines.hasNext()) {
            val line = lines.next()
            if (line.trim() == "---") {
                closed = true
                break
            }
            header += line
        }
        if (!closed) return null

        val fields = mutableMapOf("name" to "", "description" to "", "version" to "1.0.0")
        val cursor = header.listIterator()
        while (cursor.hasNext()) {
            val line = cursor.next()
            val separator = line.indexOf(':')
            if (separator < 0) continue
            val key = line.take(separator).trim().lowercase()
            val value = line.drop(separator + 1).trim()
            val resolved = if (cursor.hasNext() && (value.startsWith('|') || value.startsWith('>'))) {
                val block = mutableListOf<String>()
                while (cursor.hasNext()) {
                    val next = cursor.next()
                    if (next.isNotEmpty() && !next.first().isWhitespace()) {
                        cursor.previous()
                        break
                    }
                    block += next.trim()
                }
                if (value.startsWith('>')) block.joinToString(" ").trim()
                else block.joinToString("\n").trim('\n')
            } else value
            if (key in fields) fields[key] = resolved
        }
        val name = fields.getValue("name").takeUnless(String::isBlank) ?: return null
        return ParsedSkill(
            name = name,
            description = fields.getValue("description"),
            version = fields.getValue("version"),
            body = lines.asSequence().joinToString("\n").trim('\n'),
        )
    }

    fun encode(skill: ParsedSkill): String = listOf(
        "---", "name: ${skill.name}", "description: ${skill.description}",
        "version: ${skill.version}", "---", skill.body,
    ).joinToString("\n")
}
