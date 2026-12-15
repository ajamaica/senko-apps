package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.ImportSource
import com.usesenko.app.data.repository.SkillRepository.Skill

/** Selection and wire text for the available-skills section of the system prompt. */
internal object SkillPrompt {
    fun select(enabled: List<Skill>, now: () -> Long): List<Skill> {
        if (enabled.size <= 20) return enabled.sortedByDescending { it.updatedAt }
        val selected = linkedMapOf<String, Skill>()
        fun admit(candidates: List<Skill>, slots: Int) {
            // Filter eagerly: duplicate candidates still consume quota before ID deduplication.
            candidates.filter { it.id !in selected }.take(slots.coerceAtLeast(0))
                .forEach { selected.putIfAbsent(it.id, it) }
        }
        // Bundled entries historically have no cap, even when there are more than 20.
        admit(enabled.filter { it.importSource == ImportSource.BUNDLED }, Int.MAX_VALUE)
        val cutoff = now() - 7L * 24 * 3600 * 1000
        val recentSlots = minOf(10, 20 - selected.size)
        if (recentSlots > 0) {
            admit(enabled.filter { it.updatedAt > cutoff }.sortedByDescending { it.updatedAt }, recentSlots)
        }
        if (selected.size < 20) {
            admit(enabled.sortedByDescending { it.useCount }, 20 - selected.size)
        }
        return selected.values.toList()
    }

    fun render(enabled: List<Skill>, now: () -> Long = System::currentTimeMillis): String? {
        if (enabled.isEmpty()) return null
        val selected = select(enabled, now)
        val rows = selected.joinToString("\n") { skill ->
            val description = skill.description.take(200) + if (skill.description.length > 200) "…" else ""
            listOf(
                "  <skill>",
                "    <name>${xml(skill.name)}</name>",
                "    <description>${xml(description)}</description>",
                "    <path>/var/senko/skills/${skill.id}/SKILL.md</path>",
                "  </skill>",
            ).joinToString("\n")
        }
        val prompt = "Skills:\n" +
            "Reusable instruction sets stored at /var/senko/skills/<name>/SKILL.md. Read the SKILL.md file to load full instructions before using a skill.\n\n" +
            "<available_skills>\n$rows\n</available_skills>"
        if (enabled.size <= selected.size) return prompt
        val ids = selected.mapTo(hashSetOf()) { it.id }
        val omitted = enabled.filter { it.id !in ids }
        val names = omitted.take((100 - selected.size).coerceAtLeast(0)).joinToString(", ") { it.name }
        return "$prompt\n\n${omitted.size} more skills not shown above: $names. List /var/senko/skills/ or grep to search all."
    }

    private fun xml(value: String): String = buildString {
        for (char in value) append(when (char) {
            '&' -> "&amp;"
            '<' -> "&lt;"
            '>' -> "&gt;"
            else -> char.toString()
        })
    }
}
