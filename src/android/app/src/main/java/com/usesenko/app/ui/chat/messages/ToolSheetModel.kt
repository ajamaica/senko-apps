package com.usesenko.app.ui.chat.messages

import com.usesenko.app.browser.CheckoutHold
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.core.ToolInputJson
import org.json.JSONObject
import java.util.Locale

/**
 * Reads the tool input a sheet shows. Input can still be streaming, so a field
 * missing from the parsed object is looked up in the raw text as well.
 */
internal class ToolArgs(val raw: String) {
    /** The parsed input; an empty object while it isn't valid JSON. */
    val json: JSONObject = parse(raw) ?: JSONObject()

    /** String field [key]: parsed, else read from the partial input, else "". */
    fun text(key: String): String =
        json.optString(key, "").ifEmpty { ToolInputJson.partialString(key, raw).orEmpty() }

    companion object {
        fun parse(raw: String): JSONObject? = try { JSONObject(raw) } catch (_: Exception) { null }

        /** The fallback when no command can be found, shown as the shell prompt. */
        const val SHELL_PLACEHOLDER = "Shell command"

        /**
         * The command of a shell call: the input's `command`, then the same
         * field read from partial input, then the first line of output when it
         * starts with "$ ", then [SHELL_PLACEHOLDER] (iOS toolDescription).
         */
        fun shellCommand(json: JSONObject, block: AssistantBlock): String {
            json.optString("command", "").takeIf { it.isNotEmpty() }?.let { return it }
            ToolInputJson.partialString("command", block.toolArgs)?.takeIf { it.isNotEmpty() }?.let { return it }
            if (block.content.startsWith("$ ")) {
                val prompt = block.content.lineSequence().first()
                if (prompt.length > 2) return prompt.substring(2)
            }
            return SHELL_PLACEHOLDER
        }
    }
}

/** Where a browser call's page lives, looking back through earlier calls when it has none. */
internal object BrowserPages {

    /**
     * The URL the sheet's globe button opens: the call's own page, its input
     * `url`, or the newest earlier browser call's. Empty for other tools.
     */
    fun actionUrl(block: AssistantBlock, blocks: List<AssistantBlock>, args: ToolArgs): String {
        if (block.toolName != BROWSER) return ""
        return ownUrl(block, args) ?: earlier(block, blocks).firstNotNullOfOrNull { prev ->
            if (prev.toolName == BROWSER) urlOf(prev) else null
        }.orEmpty()
    }

    /**
     * The URL capsule above the page preview. Same as [actionUrl] except that
     * the look-back takes ANY earlier tool's page or `url` input, not only
     * browser calls (a long-standing difference, kept as is).
     */
    fun pageUrl(block: AssistantBlock, blocks: List<AssistantBlock>, args: ToolArgs): String =
        ownUrl(block, args) ?: earlier(block, blocks).firstNotNullOfOrNull(::urlOf).orEmpty()

    /**
     * Screenshot files to try in order: the call's own, then earlier browser
     * calls' from newest to oldest. The first that decodes is shown. None for a
     * call that failed or was held off a checkout: an earlier picture would look
     * like what it saw.
     */
    fun screenshotPaths(block: AssistantBlock, blocks: List<AssistantBlock>): List<String> =
        if (ToolStatusLook.isFailure(block.toolStatus) || block.content == CheckoutHold.NOT_RUN || block.content == CheckoutHold.LEFT_OUT) emptyList()
        else listOfNotNull(block.imageFilePath) +
            earlier(block, blocks).filter { it.toolName == BROWSER }.mapNotNull { it.imageFilePath }

    private fun ownUrl(block: AssistantBlock, args: ToolArgs): String? =
        block.browserURL?.takeIf { it.isNotEmpty() } ?: args.json.optString("url", "").takeIf { it.isNotEmpty() }

    private fun urlOf(prev: AssistantBlock): String? =
        prev.browserURL?.takeIf { it.isNotEmpty() }
            ?: ToolArgs.parse(prev.toolArgs)?.optString("url", "")?.takeIf { it.isNotEmpty() }

    /** Calls before [block] in [blocks], nearest first; none when [block] is first or absent. */
    private fun earlier(block: AssistantBlock, blocks: List<AssistantBlock>): List<AssistantBlock> {
        val at = blocks.indexOfFirst { it.id == block.id }
        return if (at > 0) blocks.subList(0, at).asReversed() else emptyList()
    }

    const val BROWSER = "browser_use"
}

/** The round button at the top right of the tool sheet. */
internal object ToolSheetAction {

    enum class Kind { TERMINAL, BROWSER, COPY }

    sealed interface Tap {
        /** Close the sheet, then open the terminal with [command] typed in. */
        data class OpenTerminal(val command: String) : Tap
        data class OpenBrowser(val url: String) : Tap
        data class Copy(val text: String) : Tap
        data object Nothing : Tap
    }

    fun kind(toolName: String): Kind = when (toolName) {
        "shell_execute" -> Kind.TERMINAL
        BrowserPages.BROWSER -> Kind.BROWSER
        else -> Kind.COPY
    }

    /**
     * What a tap does. A shell call without a real command does nothing; a
     * browser call without a page copies its output like any other tool.
     */
    fun tap(block: AssistantBlock, blocks: List<AssistantBlock>, args: ToolArgs): Tap {
        if (kind(block.toolName) == Kind.TERMINAL) {
            val command = ToolArgs.shellCommand(args.json, block)
            return if (command.isNotBlank() && command != ToolArgs.SHELL_PLACEHOLDER) Tap.OpenTerminal(command) else Tap.Nothing
        }
        val url = BrowserPages.actionUrl(block, blocks, args)
        return when {
            url.isNotEmpty() -> Tap.OpenBrowser(url)
            block.content.isNotEmpty() -> Tap.Copy(block.content)
            else -> Tap.Nothing
        }
    }

    /** How long the button shows a check mark after copying. */
    const val COPIED_MS = 2000L
}

/** What the body of the tool sheet shows for a call, by tool. */
internal sealed interface ToolSheetBody {

    data class Shell(val command: String) : ToolSheetBody

    /** A diff card; [resultDetail] is the "(…)" summary from the tool's result. */
    data class FileEdit(
        val path: String,
        val fileName: String,
        val removed: String,
        val added: String,
        val resultDetail: String?,
    ) : ToolSheetBody {
        val byteCount: Int get() = removed.toByteArray(Charsets.UTF_8).size + added.toByteArray(Charsets.UTF_8).size

        fun showsFooter(live: Boolean): Boolean = !live && (path.isNotEmpty() || resultDetail != null)
    }

    enum class EditorGlyph { READ, WRITE, MEMORY }

    /** The editor card used by file reads/writes and memory calls. */
    data class Editor(
        val title: String,
        val glyph: EditorGlyph,
        val body: String,
        /** Shown under a file write's card: the tool's result when it isn't the written text. */
        val trailing: String? = null,
        /** A memory lookup's keywords, prefixed to the body as "Keywords: …". */
        val keywords: String? = null,
    ) : ToolSheetBody

    data class Browser(val action: String, val pageUrl: String, val screenshotPaths: List<String>) : ToolSheetBody

    data class Image(val path: String?) : ToolSheetBody

    data object Generic : ToolSheetBody

    companion object {
        fun of(block: AssistantBlock, blocks: List<AssistantBlock>, args: ToolArgs, live: Boolean): ToolSheetBody =
            when (block.toolName) {
                "shell_execute" -> Shell(ToolArgs.shellCommand(args.json, block))
                "file_edit" -> {
                    val path = args.text("path")
                    FileEdit(
                        path = path,
                        fileName = path.substringAfterLast('/'),
                        removed = args.text("old_string"),
                        added = args.text("new_string"),
                        resultDetail = if (live || block.content.isEmpty()) null else PARENTHESIZED.find(block.content)?.value,
                    )
                }
                "file_read", "file_write" -> {
                    val writing = block.toolName == "file_write"
                    val body = if (writing) args.text("content").ifEmpty { block.content } else block.content
                    Editor(
                        title = args.text("path").substringAfterLast('/').ifEmpty { "file" },
                        glyph = if (writing) EditorGlyph.WRITE else EditorGlyph.READ,
                        body = body,
                        trailing = block.content.takeIf { writing && it.isNotEmpty() && it != body },
                    )
                }
                BrowserPages.BROWSER -> Browser(
                    action = args.json.optString("action", ""),
                    pageUrl = BrowserPages.pageUrl(block, blocks, args),
                    screenshotPaths = BrowserPages.screenshotPaths(block, blocks),
                )
                "memory_write", "memory_get" -> {
                    val writing = block.toolName == "memory_write"
                    Editor(
                        title = block.toolName,
                        glyph = EditorGlyph.MEMORY,
                        body = if (writing) args.text("content").ifEmpty { block.content } else block.content,
                        keywords = args.text("keywords").takeIf { !writing && it.isNotEmpty() },
                    )
                }
                "read_image" -> Image(block.imageFilePath)
                else -> Generic
            }

        private val PARENTHESIZED = Regex("""\(([^)]+)\)""")
    }
}

/** Sizes shown in the tool sheet's card headers. */
internal object ToolSizes {

    /** The diff card's size: whole bytes under 1 KB, else whole KB (rounded down). */
    fun diff(bytes: Int): String = if (bytes < 1024) "$bytes B" else "${bytes / 1024} KB"

    /** The editor card's size of [text]: none when empty, one decimal from 1 KB. */
    fun editor(text: String, locale: Locale = Locale.getDefault(Locale.Category.FORMAT)): String? {
        if (text.isEmpty()) return null
        val bytes = text.toByteArray(Charsets.UTF_8).size
        return if (bytes >= 1024) String.format(locale, "%.1f KB", bytes / 1024.0) else "$bytes B"
    }
}

/** Paging through a turn's tool calls at the bottom of the sheet. */
internal object ToolSheetPager {

    fun startIndex(requested: Int, count: Int): Int = requested.coerceIn(0, (count - 1).coerceAtLeast(0))

    /** The prev / position / next row shows with more than one call, or while one runs. */
    fun showsNavigation(count: Int, live: Boolean): Boolean = count > 1 || live

    fun canGoBack(index: Int): Boolean = index > 0

    fun canGoForward(index: Int, count: Int): Boolean = index < count - 1

    fun position(index: Int, count: Int): String = "${index + 1} / $count"

    /** The duration over the start time at the end of the bottom bar. */
    fun showsDuration(block: AssistantBlock, live: Boolean): Boolean = block.durationMs > 0 && !live

    fun showsStartTime(block: AssistantBlock): Boolean = block.startTimeMs > 0L
}

/** The rows of the diff card: removed lines first, then added ones. */
internal object DiffLines {

    data class Line(val text: String, val added: Boolean)

    fun of(removed: String, added: String): List<Line> =
        prefixed(removed, "- ", added = false) + prefixed(added, "+ ", added = true)

    private fun prefixed(text: String, mark: String, added: Boolean): List<Line> =
        if (text.isEmpty()) emptyList() else text.lines().map { Line(mark + it, added) }
}
