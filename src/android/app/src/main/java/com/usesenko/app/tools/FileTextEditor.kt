package com.usesenko.app.tools

import android.content.Context
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import com.usesenko.app.sandbox.GuestPaths
import com.usesenko.app.sandbox.SandboxKernel
import org.json.JSONObject
import java.io.File
import java.util.concurrent.CancellationException

object FileEditTool {
    const val NAME = "file_edit"

    fun execute(argsJson: String, sessionId: String, context: Context): ToolExecutionResult = try {
        SandboxKernel.withSessionFiles(context, sessionId, writing = true) { files ->
            val request = JSONObject(argsJson)
            val title = request.optString("tool_title", NAME)
            val supplied = request.optString("path", "")
            if (supplied.isBlank()) return@withSessionFiles invalid("'path' is required", title)
            val needle = request.optString("old_string", "")
            if (needle.isEmpty()) return@withSessionFiles invalid("'old_string' is required and cannot be empty", title)
            if (!request.has("new_string")) return@withSessionFiles invalid("'new_string' is required", title)
            val path = GuestPaths.normalize(supplied)
            if (SandboxKernel.isLinuxPathUnderReadOnlyMount(path)) {
                return@withSessionFiles invalid("$path is inside a read-only mounted folder and cannot be modified. Toggle writability in Settings → Mount External Folders if this is a mistake.", title)
            }
            val destination = files.path(path, writing = true)
            if (!destination.exists()) return@withSessionFiles invalid("File not found: $path", title)
            val contents = destination.readText()
            var matches = 0
            var cursor = 0
            while (true) {
                val found = contents.indexOf(needle, cursor)
                if (found < 0) break
                matches++
                cursor = found + needle.length
            }
            if (matches == 0) return@withSessionFiles invalid("old_string not found in $path", title)
            if (matches > 1 && !request.optBoolean("replace_all", false)) {
                return@withSessionFiles invalid("old_string found $matches times in $path. Use replace_all=true to replace all occurrences, or provide a more specific old_string that matches exactly once.", title)
            }
            val edited = contents.replace(needle, request.optString("new_string", ""))
            destination.writeText(edited)
            // Preserve the established result contract, which counts UTF-16 units.
            ToolExecutionResult("Edited $path ($matches replacement(s), ${edited.length} bytes)", true, toolTitle = title)
        }
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (failure: Exception) {
        ToolExecutionResult("Error editing file: ${failure.message}", false)
    }

    private fun invalid(reason: String, title: String) =
        ToolExecutionResult("Error: $reason", false, toolTitle = title)

    fun definition() = AgentToolDefinition(
        name = NAME,
        description = "Make targeted edits to an existing file using exact string replacement. ALWAYS use file_read first to see the current file contents before editing. Prefer file_edit over file_write when modifying existing files — only the changed part needs to be specified. The old_string must match exactly one location in the file (including whitespace/indentation), unless replace_all is true.",
        parameters = linkedMapOf(
            "tool_title" to AgentToolParam("string", "A concise summary of what this tool call does (5-10 words), shown to the user. Write it in the same language as the user. Examples: 'Fix typo in Python script', 'Update config value'."),
            "path" to AgentToolParam("string", "Absolute Linux path of the file to edit, e.g. /root/script.py."),
            "old_string" to AgentToolParam("string", "The exact text to find in the file. It must match precisely, including whitespace and indentation, and must be unique in the file unless replace_all is true."),
            "new_string" to AgentToolParam("string", "The replacement text. An empty string deletes old_string."),
            "replace_all" to AgentToolParam("boolean", "When true, replace all occurrences of old_string. Default false."),
        ),
        required = listOf("tool_title", "path", "old_string", "new_string"),
        propertyOrdering = listOf("tool_title", "path", "old_string", "new_string", "replace_all"),
    )
}
