package com.usesenko.app.service

import com.usesenko.app.R
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ToolStatusTest {
    @Test fun `every known tool id maps to its label resource`() {
        assertEquals(R.string.tool_label_shell, ToolStatus.labelRes("shell_execute"))
        assertEquals(R.string.tool_label_read_file, ToolStatus.labelRes("file_read"))
        assertEquals(R.string.tool_label_editor, ToolStatus.labelRes("file_write"))
        assertEquals(R.string.tool_label_edit_file, ToolStatus.labelRes("file_edit"))
        assertEquals(R.string.tool_label_browser, ToolStatus.labelRes("browser_use"))
        assertEquals(R.string.tool_label_read_image, ToolStatus.labelRes("read_image"))
        assertEquals(R.string.tool_label_memory, ToolStatus.labelRes("memory_write"))
        assertEquals(R.string.tool_label_memory, ToolStatus.labelRes("memory_get"))
        assertEquals(R.string.tool_label_search, ToolStatus.labelRes("web_search"))
    }

    @Test fun `labels are distinct per tool kind`() {
        val ids = listOf("shell_execute", "file_read", "file_write", "file_edit", "browser_use", "read_image", "web_search", "memory_get")
        assertEquals(ids.size, ids.map { ToolStatus.labelRes(it) }.toSet().size)
    }

    @Test fun `unknown tool has no dedicated label`() {
        assertNull(ToolStatus.labelRes("some_mcp_tool"))
        assertNull(ToolStatus.labelRes(""))
    }

    @Test fun `idle sentinel is recognised case-insensitively and never confused with display text`() {
        assertTrue(ToolStatus.isIdle(ToolStatus.IDLE))
        assertTrue(ToolStatus.isIdle("idle"))
        assertFalse(ToolStatus.isIdle("Running: shell_execute"))
        assertFalse(ToolStatus.isIdle(""))
    }

    @Test fun `a localized display word does not make a status idle`() {
        // Spanish "Inactivo" is display text only; logic must key off the sentinel.
        assertFalse(ToolStatus.isIdle("Inactivo"))
        assertFalse(ToolStatus.isIdle("待機中"))
    }

    @Test fun `display maps only the sentinel to the localized idle word`() {
        assertEquals("Inactivo", ToolStatus.displayWith(ToolStatus.IDLE) { "Inactivo" })
        assertEquals("Running: x", ToolStatus.displayWith("Running: x") { error("must not resolve idle word") })
    }

    @Test fun `a status that is already the localized idle word is shown as is`() {
        assertEquals("Inactivo", ToolStatus.displayWith("Inactivo") { "Idle?" })
    }
}
