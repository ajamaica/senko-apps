package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.Skill

internal class SkillMutationSql(private val execute: (String, Array<Any?>) -> Unit) : SkillMutations.Store {
    override fun insert(skill: Skill) {
        execute(
            """INSERT OR REPLACE INTO skills (id, name, description, version, import_source, source_url, is_enabled, installed_at, updated_at)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)""",
            arrayOf(skill.id, skill.name, skill.description, skill.version, skill.importSource.value,
                skill.sourceURL, if (skill.isEnabled) 1 else 0, skill.installedAt, skill.updatedAt),
        )
    }

    override fun update(skill: Skill, includeSource: Boolean) {
        val fields = mutableListOf("name", "description", "version")
        val values = mutableListOf<Any?>(skill.name, skill.description, skill.version)
        if (includeSource) {
            fields += listOf("import_source", "source_url")
            values.addAll(listOf(skill.importSource.value, skill.sourceURL))
        }
        fields += "updated_at"
        values += skill.updatedAt
        values += skill.id
        execute("UPDATE skills SET ${fields.joinToString(", ") { "$it=?" }} WHERE id=?", values.toTypedArray())
    }

    override fun delete(id: String) {
        for (table in listOf("skills" to "id", "session_skill_overrides" to "skill_id")) {
            execute("DELETE FROM ${table.first} WHERE ${table.second}=?", arrayOf(id))
        }
    }

    override fun enable(id: String, enabled: Boolean) {
        execute("UPDATE skills SET is_enabled=? WHERE id=?", arrayOf(if (enabled) 1 else 0, id))
    }
}
