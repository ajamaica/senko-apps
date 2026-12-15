package com.usesenko.app.ui.chat.engine.tools

import java.net.URLEncoder

/** Pieces of tool output text that need no device: shell output, `senko://` links, memory previews. */
internal object ToolOutputText {

    /** Lines a running shell command's block shows. */
    const val LIVE_SHELL_LINES = 50

    private const val GUEST_ROOT = "/var/senko/"

    const val NO_OUTPUT = "(no output)"

    /**
     * A shell command's text for the model before redaction: its output (or
     * [NO_OUTPUT] when blank, the output already [neutralize]d otherwise),
     * then the exit code when it is not 0.
     */
    fun shellText(visibleOutput: String, exitCode: Int, neutralize: (String) -> String): String {
        val body = if (visibleOutput.isBlank()) NO_OUTPUT else neutralize(visibleOutput)
        return if (exitCode != 0) "$body (exit code $exitCode)" else body
    }

    /** [content] with [line] added, keeping its last [LIVE_SHELL_LINES] lines. */
    fun appendLiveLine(content: String, line: String): String {
        val joined = if (content.isEmpty()) line else content + "\n" + line
        return ToolBlockOutcome.lastLines(joined, LIVE_SHELL_LINES)
    }

    /**
     * The `senko://` link of a guest path `/var/senko/<namespace>/<rest>`, the
     * rest URL encoded; null for a path outside `/var/senko/` or without a
     * part after the namespace.
     */
    fun senkoUrl(guestPath: String): String? {
        if (!guestPath.startsWith(GUEST_ROOT)) return null
        val inside = guestPath.removePrefix(GUEST_ROOT)
        val slash = inside.indexOf('/')
        if (slash < 0) return null
        val namespace = inside.substring(0, slash)
        val rest = URLEncoder.encode(inside.substring(slash + 1), "UTF-8").replace("+", "%20")
        return "senko://$namespace/$rest"
    }

    /** The line a saved browser artifact adds to the output. */
    fun artifactLine(url: String?): String = "\nsenko_url: $url"

    /** A memory write's preview: the first line with something on it, at most 100 chars. */
    fun memoryWritePreview(content: String): String =
        content.lineSequence().firstOrNull { it.isNotBlank() }?.take(MEMORY_PREVIEW_MAX) ?: ""

    /** A memory read's preview: [searchLabel] for keywords, else the start of the output. */
    fun memoryReadPreview(keywords: String, output: String, searchLabel: (String) -> String): String =
        if (keywords.isNotBlank()) searchLabel(keywords) else output.take(MEMORY_PREVIEW_MAX)

    private const val MEMORY_PREVIEW_MAX = 100
}
