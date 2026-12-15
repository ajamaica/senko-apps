package com.usesenko.app.ui.chat

import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Tool calls with missing or empty required arguments are answered with an error instead of run. */
class ToolPreflightTest {

    private fun tool(name: String, vararg params: String, type: String = "string") = AgentToolDefinition(
        name = name,
        description = "test tool $name",
        parameters = params.associateWith { AgentToolParam(type = type, description = it) },
        required = params.toList(),
    )

    private val fileEdit = tool("file_edit", "path", "old_string", "new_string")
    private val shell = tool("shell_execute", "command")
    private val titled = tool("titled_tool", "tool_title")
    private val tools = listOf(fileEdit, shell, titled)

    private fun check(name: String, args: JSONObject, toolList: List<AgentToolDefinition> = tools) =
        ChatViewModel.preflightValidateToolCallImpl(name, args, toolList)

    private fun args(vararg fields: Pair<String, Any?>) = JSONObject().apply {
        fields.forEach { (key, value) -> put(key, value ?: JSONObject.NULL) }
    }

    private fun edit(newString: Any?, oldString: Any? = "x", path: Any? = "/a.txt") =
        args("path" to path, "old_string" to oldString, "new_string" to newString)

    private fun assertPasses(error: String?) = assertNull(error)

    private fun assertFailsOn(error: String?, vararg fields: String) {
        assertNotNull("expected an error naming ${fields.toList()}", error)
        fields.forEach { assertTrue("<$it> not in: $error", error!!.contains(it)) }
    }

    @Test
    fun `an edit may replace text with nothing`() {
        assertPasses(check("file_edit", args("path" to "/a.txt", "old_string" to "gone", "new_string" to "")))
    }

    @Test
    fun `whitespace-only values are real values`() {
        for (value in listOf("\n", "  ", "\t")) assertPasses(check("file_edit", edit(newString = value)))
        assertPasses(check("file_edit", edit(newString = "y", oldString = "  ")))
    }

    @Test
    fun `a missing required field is reported by name`() {
        assertFailsOn(check("file_edit", args("path" to "/a.txt", "old_string" to "x")), "new_string")
    }

    @Test
    fun `empty strings are refused where they are not allowed`() {
        assertFailsOn(check("file_edit", edit(newString = "y", oldString = "")), "old_string")
        assertFailsOn(check("file_edit", edit(newString = "y", path = "")), "path")
        assertFailsOn(check("shell_execute", args("command" to "")), "command")
    }

    @Test
    fun `a JSON null counts as missing even where empty is allowed`() {
        assertFailsOn(check("file_edit", edit(newString = null)), "new_string")
        assertFailsOn(check("shell_execute", args("command" to null)), "command")
    }

    @Test
    fun `complete calls pass`() {
        assertPasses(check("file_edit", edit(newString = "y")))
        assertPasses(check("shell_execute", args("command" to "ls")))
    }

    @Test
    fun `a call with no arguments at all says so`() {
        assertFailsOn(check("shell_execute", JSONObject()), "empty arguments")
    }

    @Test
    fun `a missing title alone never blocks a call`() {
        assertPasses(check("titled_tool", JSONObject()))
        assertPasses(check("titled_tool", args("other" to "value")))
    }

    @Test
    fun `unknown tools are not checked here`() {
        assertPasses(check("not_a_real_tool", JSONObject()))
        assertPasses(check("not_a_real_tool", args("anything" to "")))
    }

    @Test
    fun `every missing field is named`() {
        assertFailsOn(check("file_edit", args("path" to "/a.txt")), "old_string", "new_string")
    }

    @Test
    fun `numbers are not checked for emptiness`() {
        val numeric = tool("numeric_tool", "count", type = "integer")
        assertPasses(check("numeric_tool", args("count" to 0), listOf(numeric)))
    }

    @Test
    fun `empty strings are allowed only for an edit's replacement text`() {
        val expected = mapOf(
            ("file_edit" to "new_string") to true,
            ("file_edit" to "old_string") to false,
            ("file_write" to "new_string") to false,
            ("shell_execute" to "command") to false,
        )
        expected.forEach { (call, allowed) ->
            assertEquals("$call", allowed, ChatViewModel.preflightEmptyStringAllowed(call.first, call.second))
        }
    }
}
