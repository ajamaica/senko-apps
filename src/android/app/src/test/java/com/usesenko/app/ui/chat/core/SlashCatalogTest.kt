package com.usesenko.app.ui.chat.core

import org.junit.Assert.assertEquals
import org.junit.Test

class SlashCatalogTest {

    @Test
    fun `built-ins keep their display order`() {
        assertEquals(listOf("clear", "compact", "memory", "thinking"), SlashCatalog.BUILT_IN_IDS)
    }

    @Test
    fun `narrowing is a case-insensitive substring match on the title`() {
        val rows = listOf("Clear", "Compact", "Memory", "my-skill")
        assertEquals(rows, SlashCatalog.narrow(rows, "") { it })
        assertEquals(listOf("Clear", "Compact"), SlashCatalog.narrow(rows, "C") { it })
        assertEquals(listOf("Compact", "Memory", "my-skill"), SlashCatalog.narrow(rows, "M") { it })
        assertEquals(listOf("my-skill"), SlashCatalog.narrow(rows, "SKI") { it })
        assertEquals(emptyList<String>(), SlashCatalog.narrow(rows, "zz") { it })
    }

    @Test
    fun `skills sort by name and servers by id, ignoring case`() {
        assertEquals(listOf("alpha", "Beta", "gamma"), SlashCatalog.orderSkills(listOf("gamma", "Beta", "alpha")) { it })
        assertEquals(listOf("a", "B", "c"), SlashCatalog.orderServers(listOf("c", "a", "B")) { it })
    }

    @Test
    fun `skill subtitle prefers the trimmed description`() {
        val skill = SlashCatalog.SkillSource("id", "n", "  does things  ", "2.0")
        assertEquals("does things", SlashCatalog.skillSubtitle(skill) { "v$it" })
        assertEquals("v2.0", SlashCatalog.skillSubtitle(skill.copy(description = "   ")) { "v$it" })
    }

    @Test
    fun `mcp subtitle is tagged and prefers the note`() {
        assertEquals("[mcp] my note", SlashCatalog.mcpSubtitle(SlashCatalog.McpSource("s", " my note ", "stdio")))
        assertEquals("[mcp] stdio: npx x", SlashCatalog.mcpSubtitle(SlashCatalog.McpSource("s", null, "stdio: npx x")))
        assertEquals("[mcp] http", SlashCatalog.mcpSubtitle(SlashCatalog.McpSource("s", "  ", "http")))
    }
}
