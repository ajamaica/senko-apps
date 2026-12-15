package com.usesenko.app.ui.chat.core

import com.usesenko.app.R
import org.junit.Assert.assertEquals
import org.junit.Test

class ToolTitlesTest {

    private val strings = mapOf(
        R.string.tool_title_shell_execute to "Run Command",
        R.string.tool_title_web_search to "Search the Web",
    )

    @Test
    fun `built-in tools use their localized title`() {
        assertEquals("Run Command", ToolTitles.title("shell_execute") { strings.getValue(it) })
        assertEquals("Search the Web", ToolTitles.title("web_search") { strings.getValue(it) })
    }

    @Test
    fun `every built-in resolves through the string table`() {
        val seen = mutableListOf<Int>()
        for (name in listOf(
            "shell_execute", "file_read", "file_write", "file_edit", "browser_use",
            "read_image", "memory_write", "memory_get", "web_search",
        )) {
            ToolTitles.title(name) { seen += it; "x" }
        }
        assertEquals(9, seen.toSet().size)
    }

    @Test
    fun `other tools are humanized without touching strings`() {
        assertEquals("Mcp Call Tool", ToolTitles.title("mcp_call_tool") { error("no lookup") })
        assertEquals("Été X", ToolTitles.humanize("été_x"))
        assertEquals("", ToolTitles.humanize("___"))
    }
}
