package com.usesenko.app.tools

import android.content.Context
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import com.usesenko.app.sandbox.GuestPaths
import com.usesenko.app.sandbox.SandboxKernel
import org.json.JSONObject
import java.io.File
import java.util.concurrent.CancellationException

object FileWriteTool {
    const val NAME = "file_write"

    fun execute(argsJson: String, sessionId: String, context: Context): ToolExecutionResult = try {
        SandboxKernel.withSessionFiles(context, sessionId, writing = true) { files ->
            val request = JSONObject(argsJson)
            val title = request.optString("tool_title", NAME)
            val supplied = request.optString("path", "")
            if (supplied.isBlank()) return@withSessionFiles invalid("'path' is required", title)
            if (!request.has("content")) return@withSessionFiles invalid("'content' is required", title)
            val path = GuestPaths.normalize(supplied)
            if (SandboxKernel.isLinuxPathUnderReadOnlyMount(path)) {
                return@withSessionFiles invalid("$path is inside a read-only mounted folder and cannot be modified. Toggle writability in Settings → Mount External Folders if this is a mistake.", title)
            }
            val content = request.optString("content", "")
            files.mkdir(File(path).parent ?: "/", parents = true)
            val destination = files.path(path, writing = true)
            if (request.optBoolean("append", false)) destination.appendText(content) else destination.writeText(content)
            ToolExecutionResult("Wrote to $path (${destination.length()} bytes)", true, toolTitle = title)
        }
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (failure: Exception) {
        ToolExecutionResult("Error writing file: ${failure.message}", false)
    }

    private fun invalid(reason: String, title: String) =
        ToolExecutionResult("Error: $reason", false, toolTitle = title)

    fun definition() = AgentToolDefinition(
        name = NAME,
        description = "Write content to a file on the Linux filesystem. Faster than shell_execute for writing files. Creates the file if it doesn't exist. Use append mode to add to existing files.",
        parameters = linkedMapOf(
            "tool_title" to AgentToolParam("string", "A concise summary of what this tool call does (5-10 words), shown to the user. Write it in the same language as the user. Examples: 'Create Python statistics script', 'Write configuration file'."),
            "path" to AgentToolParam("string", "Absolute Linux path of the file to write, e.g. /root/test.txt."),
            "content" to AgentToolParam("string", "The text content to write to the file."),
            "append" to AgentToolParam("boolean", "When true, append to the existing file instead of overwriting it. Default false."),
            "create_dirs" to AgentToolParam("boolean", "Not needed: parent directories that do not exist are always created."),
        ),
        required = listOf("tool_title", "path", "content"),
        propertyOrdering = listOf("tool_title", "path", "content", "append", "create_dirs"),
    )
}
