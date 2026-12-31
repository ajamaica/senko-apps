package com.usesenko.app.ui.chat.blocks

/** What a card asks the chat to do. Contract: src/shared/blocks/README.md ("Card actions"). */
sealed interface RichBlockAction {
    data class SendPrompt(val text: String) : RichBlockAction
    data class RunCommand(val command: String, val args: List<String>) : RichBlockAction
    data class OpenUrl(val url: String) : RichBlockAction
    /** Opens [url] in the chat's Senko browser with the person in control. */
    data class OpenInBrowser(val url: String) : RichBlockAction
}

/** [userEnabledActions]: the user tapped "Enable actions" on a card loaded from history. */
data class RichBlockActionRequest(
    val messageId: String,
    val language: String,
    val action: RichBlockAction,
    val userEnabledActions: Boolean = false,
)

sealed interface RichBlockActionResult {
    data object Sent : RichBlockActionResult
    data object Opened : RichBlockActionResult
    data class CommandOutput(val output: String, val exitCode: Int) : RichBlockActionResult
    data class Rejected(val reason: String) : RichBlockActionResult
}

/** language → command → allowed first arguments. */
typealias RichBlockAllowlist = Map<String, Map<String, Set<String>>>

object RichBlockCommandPolicy {
    /**
     * Shipped entries; see src/shared/blocks/README.md ("Allowlist"). Every command here needs an
     * OffloadGate.commandPermissions entry (RichBlockPermissionsTest). No checklist/home: Android has no
     * reminders command (checklists tick locally) and no home card.
     */
    val allowlist: RichBlockAllowlist = mapOf(
        "agenda" to mapOf("android-calendar" to setOf("create")),
    )

    /** argv for the handler (passed verbatim, no shell), or null when not allowed for this block. */
    fun argv(language: String, command: String, args: List<String>, allowlist: RichBlockAllowlist = this.allowlist): List<String>? {
        val sub = args.firstOrNull() ?: return null
        if (allowlist[language]?.get(command)?.contains(sub) != true) return null
        if (args.any { '\u0000' in it }) return null
        return listOf(command) + args
    }

    private val BARE = Regex("^[A-Za-z0-9_./:=@%+-]+$")

    /** Shell-style rendering used only for the human/model-readable note. */
    fun display(argv: List<String>): String =
        argv.joinToString(" ") { if (BARE.matches(it)) it else "'" + it.replace("'", "'\\''") + "'" }
}

/** Notes about card actions, prefixed to the next user message so the model sees them. */
object RichBlockNotes {
    /** Longest note, in code points; longer command lines are cut and end with "…". */
    const val MAX_NOTE_LENGTH = 300

    /**
     * `[Card action] ran <line> (exit <code>)`, always one line: control characters in [line]
     * are escaped (\n, \r, \t, others as \uXXXX) so block content can't fake extra note lines.
     */
    fun cardAction(line: String, exitCode: Int): String {
        val prefix = "[Card action] ran "
        val suffix = " (exit $exitCode)"
        val escaped = escape(line)
        val room = MAX_NOTE_LENGTH - prefix.length - suffix.length
        val body = if (escaped.codePointCount(0, escaped.length) <= room) escaped
            else escaped.substring(0, escaped.offsetByCodePoints(0, room - 1)) + "…"
        return prefix + body + suffix
    }

    private fun escape(s: String): String = buildString {
        s.forEach { c ->
            when {
                c == '\n' -> append("\\n")
                c == '\r' -> append("\\r")
                c == '\t' -> append("\\t")
                c.code < 0x20 || c.code in 0x7F..0x9F || c == '\u2028' || c == '\u2029' ->
                    append("\\u%04X".format(c.code))
                else -> append(c)
            }
        }
    }

    fun prefixed(text: String, notes: List<String>): String =
        if (notes.isEmpty()) text else notes.joinToString("\n") + "\n\n" + text
}
