package com.usesenko.app.tools

import android.content.Context
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import com.usesenko.app.sandbox.GuestPaths
import com.usesenko.app.sandbox.SandboxKernel
import org.json.JSONObject
import java.io.File
import java.util.concurrent.CancellationException

object FileReadTool {
    const val NAME = "file_read"

    fun execute(argsJson: String, sessionId: String, context: Context): ToolExecutionResult = try {
        SandboxKernel.withSessionFiles(context, sessionId) { files ->
            val request = JSONObject(argsJson)
            val title = request.optString("tool_title", NAME)
            val supplied = request.optString("path", "")
            if (supplied.isBlank()) return@withSessionFiles invalid("'path' is required", title)
            val path = GuestPaths.normalize(supplied)
            val info = files.stat(path)
            if (info.isDirectory) return@withSessionFiles invalid("Path is a directory: $path", title)
            val source = files.path(path)
            val binary = source.inputStream().use { input ->
                val prefix = ByteArray(8192)
                val count = input.read(prefix)
                (0 until count).any { prefix[it] == 0.toByte() }
            }
            if (binary) return@withSessionFiles ToolExecutionResult(
                "[$path | ${source.length()} bytes | binary file — cannot display contents]", true, toolTitle = title,
            )
            val lines = source.readLines()
            val tail = request.optString("direction", "head") == "tail"
            val limit = if (request.has("lines")) request.optInt("lines") else lines.size
            val offset = request.optInt("offset", 1).coerceAtLeast(1) - 1
            var start = if (tail) (lines.size - limit).coerceAtLeast(0) else offset
            val boundedStart = if (tail) start else start.coerceAtMost(lines.size)
            val end = if (tail) lines.size else (boundedStart + limit).coerceAtMost(lines.size)
            val window = lines.subList(boundedStart, end)
            // One tool result stays under 80,000 characters whatever the model asks for:
            // a larger one stalls chat text layout. The reply reports the file size, so
            // the model can page with offset and lines. iOS has the same ceiling.
            val maximum = request.optInt("max_length", 15000).coerceAtMost(80_000)
            var text = window.joinToString("\n")
            var shown = window.size
            val truncated = text.length > maximum
            if (truncated) {
                val kept = ArrayList<String>()
                var used = 0
                for (line in if (tail) window.asReversed() else window) {
                    val cost = line.length + 1
                    if (used + cost > maximum) break
                    kept.add(line)
                    used += cost
                }
                if (kept.isEmpty()) {
                    kept.add(if (tail) (window.lastOrNull() ?: "").takeLast(maximum) else (window.firstOrNull() ?: "").take(maximum))
                }
                if (tail) kept.reverse()
                shown = kept.size
                text = kept.joinToString("\n")
                if (tail) start = lines.size - shown
            }
            val last = start + shown
            val note = if (!truncated) "" else if (!tail && last < lines.size) {
                " | truncated at $maximum chars, next_offset=${last + 1}"
            } else {
                " | truncated at $maximum chars, retry with a smaller lines value"
            }
            ToolExecutionResult("[$path | ${source.length()} bytes | ${lines.size} lines | showing ${start + 1}-$last of ${lines.size}$note]\n$text", true, toolTitle = title)
        }
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (failure: Exception) {
        ToolExecutionResult("Error reading file: ${failure.message}", false)
    }

    private fun invalid(reason: String, title: String) =
        ToolExecutionResult("Error: $reason", false, toolTitle = title)

    fun definition() = AgentToolDefinition(
        name = NAME,
        description = "Read a file from the Linux filesystem. Faster than shell_execute for reading files — no shell overhead. Returns file content with metadata. Rejects binary files.",
        parameters = linkedMapOf(
            "tool_title" to AgentToolParam("string", "A concise summary of what this tool call does (5-10 words), shown to the user. Write it in the same language as the user. Examples: 'Read Python script contents', 'Check system configuration file'."),
            "path" to AgentToolParam("string", "Absolute Linux path of the file to read, e.g. /var/senko/workspace/data.csv."),
            "offset" to AgentToolParam("integer", "1-based line number to start reading from. Default 1; ignored when direction is tail. When a previous read was truncated, its header ends with next_offset=N: pass that N as offset to continue where it stopped."),
            "lines" to AgentToolParam("integer", "Maximum number of lines to return. Default all lines, up to max_length."),
            "max_length" to AgentToolParam("integer", "Maximum character length of the returned content. Default 15000."),
            "direction" to AgentToolParam("string", "Read direction: head (from the start, the default) or tail (from the end of the file)."),
        ),
        required = listOf("tool_title", "path"),
        propertyOrdering = listOf("tool_title", "path", "offset", "lines", "direction", "max_length"),
    )
}
