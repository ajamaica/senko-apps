package com.usesenko.app.ui.chat.engine.tools

import org.json.JSONObject

/**
 * The model-facing text of a tool call the loop refused or ran from repaired
 * arguments (FS2 to FS5), and how a repair is recognised as a cut-short
 * argument stream.
 */
internal object ToolCallNotes {

    private const val TRUNCATION_PREFIX = "truncation+"

    /** Tools whose cut-short arguments would write an incomplete file. */
    val FILE_WRITERS = setOf("file_write", "file_edit")

    const val LOOP_BLOCKED_DEFAULT = "[LOOP BLOCKED] tool execution blocked"

    /** The repair entry that closed a cut-short argument stream, if any. */
    fun truncationTag(changes: List<String>): String? = changes.firstOrNull { it.startsWith(TRUNCATION_PREFIX) }

    /** FS2: a write refused because its arguments arrived cut short. */
    fun refusedCutShortWrite(tag: String, args: JSONObject): String {
        val path = args.optString("path").ifBlank { args.optString("file_path") }
        val target = if (path.isBlank()) "" else " to $path"
        return "Error: This call was NOT executed. Its argument stream was truncated in transit (repair strategy: $tag), " +
            "so the `content` your client sent was cut short and would have written an incomplete file$target. " +
            "Nothing was written to disk — the target file is unchanged.\n\n" +
            "The most likely cause is the response hitting its output-token limit mid-argument. " +
            "Re-issue this write in smaller pieces: write the first part, then append the rest with follow-up calls, " +
            "rather than repeating the same oversized call."
    }

    /** FS3: appended to what a call run from auto-closed arguments returned. */
    fun repairedRunNote(tag: String): String =
        "\n\n<system-reminder>The argument stream for this call was truncated in transit and auto-closed by the client " +
            "(repair strategy: $tag) before execution. The arguments actually used may be incomplete — verify the result " +
            "and re-issue the call with complete arguments if anything is missing.</system-reminder>"

    /** FS4: a call refused before execution; [reason] is the preflight's own text. */
    fun preflightRefusal(reason: String): String =
        "Error: Tool call rejected before execution. $reason The arguments your client sent were empty or missing " +
            "required fields — re-issue the call with all required parameters filled in. " +
            "Do not retry with the same empty arguments."

    /** FS6. */
    fun unknownTool(name: String): String = "Unknown tool: $name"

    /** The args' `tool_title`, when it says something. */
    fun statusTitle(args: JSONObject): String? = args.optString("tool_title").takeIf { it.isNotBlank() }
}
