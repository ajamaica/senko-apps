package com.usesenko.app.ui.chat.messages

import com.usesenko.app.ui.chat.AssistantBlock
import org.json.JSONArray
import org.json.JSONObject

/**
 * The text "Copy details" on a tool pill puts on the clipboard: the call (name,
 * id, input) and then its result, laid out so it reads well pasted back into a
 * chat or an issue.
 */
internal object ToolClipboardText {

    fun of(block: AssistantBlock): String {
        val result = block.content
        val sb = StringBuilder()
        sb.append("## Tool Call\n")
        sb.append("name: ${block.toolName}\n")
        sb.append("id: ${block.id}\n")
        sb.append("input:\n${readableInput(block.toolArgs)}\n")
        sb.append("\n## Tool Result\n")
        sb.append("(${result.length} chars, ${ToolStatusLook.clipboardWord(block.toolStatus)})\n")
        sb.append(result)
        return sb.toString()
    }

    /**
     * Input JSON indented by two when it is a whole object or array; anything
     * else (partial input still streaming, plain text) verbatim; "(none)" when
     * blank.
     */
    fun readableInput(args: String): String {
        if (args.isBlank()) return "(none)"
        val pretty = try {
            when (args.trimStart().first()) {
                '{' -> JSONObject(args).toString(2)
                '[' -> JSONArray(args).toString(2)
                else -> null
            }
        } catch (_: Exception) {
            null
        }
        return pretty ?: args
    }
}
