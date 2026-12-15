package com.usesenko.app.data.repository

import android.database.Cursor
import com.usesenko.app.data.repository.SkillRepository.Skill
import java.lang.reflect.Proxy
import org.junit.Assert.*
import org.junit.Test

class SkillSessionEligibilityTest {
    private class Rows(private val rows: List<Pair<String, Int>>, private val failRead: Boolean = false) {
        var closed = false
        private var position = -1
        val cursor = Proxy.newProxyInstance(Cursor::class.java.classLoader, arrayOf(Cursor::class.java)) { _, method, args ->
            when (method.name) {
                "moveToFirst" -> { position = 0; rows.isNotEmpty() }
                "moveToNext" -> { position++; position < rows.size }
                "getString" -> { check(args!![0] == 0); rows[position].first }
                "getInt" -> {
                    if (failRead) throw IllegalStateException("fixture read failure")
                    rows[position].second
                }
                "close" -> { closed = true; null }
                else -> error("Unexpected cursor call: ${method.name}")
            }
        } as Cursor
    }
    private fun skill(id: String, enabled: Boolean = true) =
        Skill(id = id, name = id, isEnabled = enabled, installedAt = 0, updatedAt = 0)

    @Test fun emptyAndManagedOnlySnapshotsDoNotQueryTheDatabase() {
        val eligibility = SkillSessionEligibility { _, _ -> throw AssertionError("unnecessary query") }
        assertEquals(emptyList<Skill>(), eligibility.enabled(emptyList(), "session", true))
        val managed = skill("typesafe-ai", false)
        assertEquals(emptyList<Skill>(), eligibility.enabled(listOf(managed), "session", false))
        assertEquals(listOf(managed), eligibility.enabled(listOf(managed), "session", true))
    }

    @Test fun aThousandSkillsNeedOneParameterizedSessionQuery() {
        val rows = Rows(listOf("0" to 0, "1" to 1))
        var queries = 0
        val session = "quoted' session"
        val eligibility = SkillSessionEligibility { sql, args ->
            queries++
            assertEquals("SELECT skill_id, is_enabled FROM session_skill_overrides WHERE session_id=?", sql)
            assertArrayEquals(arrayOf(session), args)
            rows.cursor
        }
        val skills = (0 until 1000).map { skill("$it", it % 2 == 0) }
        val enabled = eligibility.enabled(skills, session, false)
        assertEquals(1, queries)
        assertTrue(rows.closed)
        assertEquals(500, enabled.size)
        assertEquals("1", enabled.first().id)
        assertFalse(enabled.any { it.id == "0" })
    }

    @Test fun overridesPreserveFalseValuesAndOnlyOneMeansEnabled() {
        val rows = Rows(listOf("off" to 0, "on" to 1, "two" to 2, "negative" to -1, "unknown" to 1))
        val eligibility = SkillSessionEligibility { _, _ -> rows.cursor }
        val skills = listOf(skill("off"), skill("on", false), skill("two"), skill("negative"), skill("default"))
        assertEquals(listOf("on", "default"), eligibility.enabled(skills, "s", false).map { it.id })
    }

    @Test fun managedEligibilityIgnoresItsOverrideWhileOrdinarySkillsUseTheSnapshot() {
        for (usesSenko in listOf(false, true)) {
            val rows = Rows(listOf("typesafe-ai" to 0, "regular" to 1))
            val eligibility = SkillSessionEligibility { _, _ -> rows.cursor }
            val managed = skill("typesafe-ai", false)
            val regular = skill("regular", false)
            assertEquals(if (usesSenko) listOf(managed, regular) else listOf(regular),
                eligibility.enabled(listOf(managed, regular), "s", usesSenko))
        }
    }

    @Test fun absentOverridesUseFirstMatchingDefaultForDuplicateIdsAndKeepInputOrder() {
        val rows = Rows(emptyList())
        val eligibility = SkillSessionEligibility { _, _ -> rows.cursor }
        val skills = listOf(skill("on"), skill("off", false), skill("on", false), skill("off"))
        assertEquals(listOf(skills[0], skills[2]), eligibility.enabled(skills, "s", false))
    }

    @Test fun bulkCursorClosesWhenReadingARowFails() {
        val rows = Rows(listOf("id" to 1), failRead = true)
        val eligibility = SkillSessionEligibility { _, _ -> rows.cursor }
        assertThrows(IllegalStateException::class.java) { eligibility.enabled(listOf(skill("id")), "s", false) }
        assertTrue(rows.closed)
    }

    @Test fun explicitSingleSkillOverridesDoNotEvaluateTheFallback() {
        for (flag in listOf(0, 1, 2)) {
            val rows = Rows(listOf("skill" to flag))
            val eligibility = SkillSessionEligibility { sql, args ->
                assertEquals("SELECT is_enabled FROM session_skill_overrides WHERE session_id=? AND skill_id=?", sql)
                assertArrayEquals(arrayOf("session", "skill"), args)
                rows.cursor
            }
            assertEquals(flag == 1, eligibility.isEnabled("session", "skill") { throw AssertionError("fallback") })
            assertTrue(rows.closed)
        }
    }

    @Test fun aMissingSingleOverrideClosesTheCursorBeforeEvaluatingFallback() {
        val rows = Rows(emptyList())
        var fallbackCalls = 0
        val eligibility = SkillSessionEligibility { _, _ -> rows.cursor }
        assertTrue(eligibility.isEnabled("session", "skill") {
            assertTrue(rows.closed)
            fallbackCalls++
            true
        })
        assertEquals(1, fallbackCalls)
    }

    @Test fun singleSkillCursorClosesOnReadFailureWithoutEvaluatingFallback() {
        val rows = Rows(listOf("skill" to 1), failRead = true)
        val eligibility = SkillSessionEligibility { _, _ -> rows.cursor }
        assertThrows(IllegalStateException::class.java) {
            eligibility.isEnabled("s", "skill") { throw AssertionError("fallback after failed read") }
        }
        assertTrue(rows.closed)
    }

    @Test fun queryFailuresPropagateInsteadOfEnablingSkillsByDefault() {
        val error = IllegalStateException("query failed")
        val eligibility = SkillSessionEligibility { _, _ -> throw error }
        assertSame(error, runCatching { eligibility.enabled(listOf(skill("id")), "s", false) }.exceptionOrNull())
        assertSame(error, runCatching { eligibility.isEnabled("s", "id") { true } }.exceptionOrNull())
    }
}
