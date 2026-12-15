package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.ImportSource
import com.usesenko.app.data.repository.SkillRepository.Skill
import org.junit.Assert.*
import org.junit.Test

class SkillPromptTest {
    private val day = 24L * 3600 * 1000
    private val now = 10 * day
    private fun skill(id: String, updated: Long = 0, used: Double = 0.0, bundled: Boolean = false) =
        Skill(id = id, name = id, description = "", installedAt = 0, updatedAt = updated, useCount = used,
            importSource = if (bundled) ImportSource.BUNDLED else ImportSource.FILE)
    private fun selected(skills: List<Skill>) = SkillPrompt.select(skills) { now }.map { it.id }

    @Test fun emptyInputProducesNoPromptAndDoesNotReadTheClock() {
        assertNull(SkillPrompt.render(emptyList()) { throw AssertionError("clock") })
    }

    @Test fun singleSkillTextKeepsTheExactWireFormatAndEscaping() {
        val value = skill("id").copy(name = "<A&B> \"quoted\"", description = "x &amp; <y>")
        val expected = "Skills:\n" +
            "Reusable instruction sets stored at /var/senko/skills/<name>/SKILL.md. Read the SKILL.md file to load full instructions before using a skill.\n\n" +
            "<available_skills>\n" +
            "  <skill>\n" +
            "    <name>&lt;A&amp;B&gt; \"quoted\"</name>\n" +
            "    <description>x &amp;amp; &lt;y&gt;</description>\n" +
            "    <path>/var/senko/skills/id/SKILL.md</path>\n" +
            "  </skill>\n" +
            "</available_skills>"
        assertEquals(expected, SkillPrompt.render(listOf(value)) { throw AssertionError("clock") })
    }

    @Test fun twentyOrFewerSkillsUseOnlyStableUpdateOrdering() {
        val values = listOf(skill("old-bundled", bundled = true), skill("a", 20), skill("b", 20),
            skill("used", 10, 1000.0))
        assertEquals(listOf("a", "b", "used", "old-bundled"), selected(values))
        assertEquals((19 downTo 0).map { "$it" }, selected((0 until 20).map { skill("$it", it.toLong()) }))
    }

    @Test fun crossingTwentyChangesToTieredSelection() {
        val values = (0 until 20).map { skill("$it", it.toLong(), it.toDouble()) } + skill("bundled", bundled = true)
        assertEquals(listOf("bundled") + (19 downTo 1).map { "$it" }, selected(values))
    }

    @Test fun bundledThenTenRecentThenUsageFillThePromptInThatOrder() {
        val values = listOf(skill("b1", bundled = true), skill("b2", bundled = true)) +
            (0 until 15).map { skill("r$it", now - it) } +
            (0 until 9).map { skill("u$it", used = 1000.0 - it) }
        assertEquals(listOf("b1", "b2") + (0 until 10).map { "r$it" } + (0 until 8).map { "u$it" }, selected(values))
    }

    @Test fun bundledEntriesRetainTheirHistoricalUncappedInputOrder() {
        val bundled = (0 until 25).map { skill("b$it", now - it, bundled = true) }
        assertEquals(bundled.map { it.id }, selected(bundled + skill("other", now + 1, 10000.0)))
    }

    @Test fun recentCutoffIsStrictAndUsesTheClockOnce() {
        val cutoff = now - 7 * day
        val values = listOf(skill("boundary", cutoff), skill("inside", cutoff + 1)) +
            (0 until 21).map { skill("old$it", used = 1000.0 - it) }
        var reads = 0
        val result = SkillPrompt.select(values) { reads++; now }.map { it.id }
        assertEquals(1, reads)
        assertEquals("inside", result.first())
        assertFalse("boundary" in result)
    }

    @Test fun timestampAndUseCountTiesKeepInputOrderWithinEachTier() {
        val values = (0 until 12).map { skill("recent$it", now) } +
            (0 until 15).map { skill("used$it", used = 100.0) }
        assertEquals((0 until 10).map { "recent$it" } + (0 until 10).map { "used$it" }, selected(values))
    }

    @Test fun duplicateRecentCandidatesConsumeQuotaBeforeIdDeduplication() {
        val values = List(10) { skill("same", now) } + skill("later-recent", now - 1) +
            (0 until 20).map { skill("used$it", used = 100.0 - it) }
        assertEquals(listOf("same") + (0 until 19).map { "used$it" }, selected(values))
        assertTrue(SkillPrompt.render(values) { now }!!.endsWith(
            "2 more skills not shown above: later-recent, used19. List /var/senko/skills/ or grep to search all."))
    }

    @Test fun duplicateOnlyLargeInputsRetainTheZeroOmittedFooter() {
        val result = SkillPrompt.render(List(25) { skill("same") }) { now }!!
        assertTrue(result.endsWith("0 more skills not shown above: . List /var/senko/skills/ or grep to search all."))
    }

    @Test fun descriptionTruncationOccursBeforeEscapingAndUsesUtf16Length() {
        val exact = SkillPrompt.render(listOf(skill("exact").copy(description = "&".repeat(200))))!!
        assertTrue(exact.contains("<description>${"&amp;".repeat(200)}</description>"))
        val split = SkillPrompt.render(listOf(skill("split").copy(description = "x".repeat(199) + "😀")))!!
        assertTrue(split.contains("<description>${"x".repeat(199)}\uD83D…</description>"))
    }

    @Test fun omittedNamesKeepInputOrderAndTheHundredNameBudget() {
        val values = (0 until 150).map { skill("skill-$it", used = 150.0 - it) }
        val suffix = "130 more skills not shown above: " + (20 until 100).joinToString(", ") { "skill-$it" } +
            ". List /var/senko/skills/ or grep to search all."
        assertTrue(SkillPrompt.render(values) { now }!!.endsWith(suffix))
    }

    @Test fun moreThanAHundredBundledSkillsLeaveNoOmittedNameSlots() {
        val values = (0 until 101).map { skill("b$it", bundled = true) } + skill("other")
        assertTrue(SkillPrompt.render(values) { now }!!.endsWith(
            "1 more skills not shown above: . List /var/senko/skills/ or grep to search all."))
    }

    @Test fun pathsAndOmittedNamesKeepTheirExistingLiteralEncoding() {
        val value = skill("id&literal")
        assertTrue(SkillPrompt.render(listOf(value))!!.contains("/var/senko/skills/id&literal/SKILL.md"))
        val values = (0 until 20).map { skill("b$it", bundled = true) } + skill("name<&")
        assertTrue(SkillPrompt.render(values) { now }!!.endsWith(
            "1 more skills not shown above: name<&. List /var/senko/skills/ or grep to search all."))
    }

    @Test fun nonfiniteUsageValuesUseTheExistingDoubleSortOrder() {
        val values = listOf(skill("nan", used = Double.NaN), skill("inf", used = Double.POSITIVE_INFINITY)) +
            (0 until 20).map { skill("finite$it", used = it.toDouble()) } +
            skill("negative", used = Double.NEGATIVE_INFINITY)
        assertEquals(listOf("nan", "inf") + (19 downTo 2).map { "finite$it" }, selected(values))
    }
}
