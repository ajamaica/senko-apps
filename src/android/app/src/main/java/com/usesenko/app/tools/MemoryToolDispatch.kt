package com.usesenko.app.tools

import com.usesenko.app.data.repository.MemoryRepository
import org.json.JSONObject
import java.util.concurrent.CancellationException

object MemoryTools {
    data class ToolResult(
        val output: String,
        val success: Boolean,
        val toolTitle: String = "",
    )

    fun executeMemoryWrite(inputJson: String, repository: MemoryRepository): ToolResult =
        interpret(inputJson) { input ->
            val title = input.optString("tool_title", "memory_write")
            val content = input.optString("content", "")
            if (content.isBlank()) {
                ToolResult("Error: Missing required 'content' parameter", false, title)
            } else {
                val reply = repository.writeMemory(content)
                ToolResult(reply, reply.startsWith("Memory saved"), title)
            }
        }

    fun executeMemoryGet(inputJson: String, repository: MemoryRepository): ToolResult =
        interpret(inputJson) { input ->
            val title = input.optString("tool_title", "memory_get")
            val reply = repository.getMemory(
                input.optString("keywords", ""),
                input.optString("scope", "all"),
            )
            ToolResult(reply, true, title)
        }

    private inline fun interpret(arguments: String, operation: (JSONObject) -> ToolResult): ToolResult =
        try {
            operation(JSONObject(arguments))
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: Exception) {
            ToolResult("Error: ${failure.message}", false)
        }
}
