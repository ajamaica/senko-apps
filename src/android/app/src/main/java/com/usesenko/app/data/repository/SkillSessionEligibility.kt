package com.usesenko.app.data.repository

import android.database.Cursor
import com.usesenko.app.data.repository.SkillRepository.Skill

/** Read overrides once per prompt; keep the public single-skill lookup lazy about its fallback. */
internal class SkillSessionEligibility(private val query: (String, Array<String>) -> Cursor) {
    fun isEnabled(sessionId: String, skillId: String, fallback: () -> Boolean): Boolean {
        val override = query(
            "SELECT is_enabled FROM session_skill_overrides WHERE session_id=? AND skill_id=?",
            arrayOf(sessionId, skillId),
        ).use { if (it.moveToFirst()) it.getInt(0) == 1 else null }
        return override ?: fallback()
    }

    fun enabled(skills: List<Skill>, sessionId: String, usesSenko: Boolean): List<Skill> {
        val overrides = if (skills.any { !it.isSenkoManaged }) {
            query("SELECT skill_id, is_enabled FROM session_skill_overrides WHERE session_id=?", arrayOf(sessionId))
                .use { cursor ->
                    buildMap {
                        while (cursor.moveToNext()) putIfAbsent(cursor.getString(0), cursor.getInt(1) == 1)
                    }
                }
        } else emptyMap()
        // Preserve first-match defaults even if an in-memory fixture contains duplicate IDs.
        val defaults = mutableMapOf<String, Boolean>()
        skills.forEach { defaults.putIfAbsent(it.id, it.isEnabled) }
        return skills.filter { skill ->
            if (skill.isSenkoManaged) usesSenko else overrides[skill.id] ?: defaults.getValue(skill.id)
        }
    }
}
