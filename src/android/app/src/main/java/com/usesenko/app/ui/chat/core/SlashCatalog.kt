package com.usesenko.app.ui.chat.core

/**
 * Rules for the rows of the "/" menu that do not depend on Android: which
 * built-ins exist and in what order, how installed skills and MCP servers
 * become rows, and how the typed filter narrows the list. The ViewModel
 * glue supplies localized strings and icons.
 */
internal object SlashCatalog {

    /** Built-in command ids, in display order. */
    val BUILT_IN_IDS: List<String> = listOf("clear", "compact", "memory", "thinking")

    const val SKILL_ID_PREFIX = "skill:"
    const val MCP_ID_PREFIX = "mcp:"
    const val MCP_TAG = "[mcp]"

    /** A skill as the menu sees it. */
    data class SkillSource(val id: String, val name: String, val description: String, val version: String)

    /** An MCP server as the menu sees it. */
    data class McpSource(val id: String, val note: String?, val transportSummary: String)

    /** Skills sorted the way the menu lists them (case-insensitive name). */
    fun <T> orderSkills(skills: List<T>, name: (T) -> String): List<T> = skills.sortedBy { name(it).lowercase() }

    /** MCP servers sorted the way the menu lists them (case-insensitive id). */
    fun <T> orderServers(servers: List<T>, id: (T) -> String): List<T> = servers.sortedBy { id(it).lowercase() }

    /** Skill subtitle: its trimmed description, else the localized version line. */
    fun skillSubtitle(skill: SkillSource, versionLine: (String) -> String): String =
        skill.description.trim().ifEmpty { versionLine(skill.version) }

    /** MCP subtitle: "[mcp] <note>" when the server has a note, else its transport. */
    fun mcpSubtitle(server: McpSource): String {
        val note = server.note?.trim().orEmpty()
        return "$MCP_TAG ${note.ifEmpty { server.transportSummary }}"
    }

    /**
     * Narrow [rows] to titles containing [filter], ignoring case. An empty
     * filter keeps every row.
     */
    fun <T> narrow(rows: List<T>, filter: String, title: (T) -> String): List<T> {
        val needle = filter.lowercase()
        if (needle.isEmpty()) return rows
        return rows.filter { needle in title(it).lowercase() }
    }
}
