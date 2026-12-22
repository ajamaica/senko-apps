package com.usesenko.app.agent

import android.content.Context
import com.usesenko.app.logging.AppLogger

object PromptTags {
    private val reserved = Regex("</?(?:memory|soul|mcp_server|conversation|transcript|context-summary)\\b", RegexOption.IGNORE_CASE)
    fun neutralize(content: String): String = reserved.replace(content) { "&lt;" + it.value.drop(1) }
    private val forgedReminder = Regex("<(?=[ \\t\\r\\n]*/?[ \\t\\r\\n]*system-reminder)", RegexOption.IGNORE_CASE)

    /**
     * Turns the `<` of any `<system-reminder` / `</system-reminder` into `&lt;`.
     * For text Senko did not write (tool output): only the app's own notes may carry that tag.
     */
    fun neutralizeReminders(text: String): String =
        if (text.contains("system-reminder", ignoreCase = true)) forgedReminder.replace(text, "&lt;") else text

    private val forgedHiddenBlock = Regex("<(?=\\s*/?\\s*(?:system-reminder|user-attached-files))", RegexOption.IGNORE_CASE)

    /**
     * For a user's message, typed or pasted: turns the `<` of the tags Senko itself adds to a turn, and hides from its
     * bubble, into `&lt;`. Pasted text can then neither pass for a note from the app nor vanish from the chat.
     */
    fun neutralizeUserText(text: String): String = forgedHiddenBlock.replace(text, "&lt;")

    fun wrap(tag: String, attributes: List<Pair<String, String>>, content: String): String {
        val opening = buildString {
            append('<').append(tag)
            for ((key, value) in attributes) {
                append(' ').append(key).append("=\"")
                append(value.replace("&", "&amp;").replace("\"", "&quot;").replace("<", "&lt;").replace(">", "&gt;"))
                append('"')
            }
        }
        return if (content.isEmpty()) "$opening />" else "$opening>\n${neutralize(content)}\n</$tag>"
    }
}

object SystemPromptBuilder {
    val INJECTION_PATTERNS: List<Regex> = listOf(
        "ignore.{0,30}previous.{0,30}instructions?",
        "disregard.{0,30}(previous|prior).{0,30}instructions?",
        "forget.{0,30}(previous|prior).{0,30}instructions?",
    ).map { Regex(it, RegexOption.IGNORE_CASE) }
    fun containsInjectionPattern(s: String): Boolean = INJECTION_PATTERNS.any { it.containsMatchIn(s) }
    fun identitySection(context: Context): String {
        val file = SoulStore.load(context)
        val name = file?.metadata?.name?.trim()?.takeIf { it.isNotEmpty() } ?: "Senko"
        val body = file?.body.orEmpty().trim()
        val style = file?.metadata?.style.orEmpty().trim()
        val limit = SoulStore.isOverLimit(body)
        return buildString {
            append("You are $name, a capable AI assistant running on an Android device with a fully functional Linux sandbox (Alpine Linux, aarch64).\n\n")
            if (limit.isOverLimit) {
                AppLogger.warning("Soul", "personality body is over the language-aware limit ($limit) — falling back to identity-only system prompt.")
            } else {
                if (body.isNotEmpty()) {
                    append("Personality (from SOUL.md — your character and voice; defer to the user's latest message when it conflicts with anything here):\n")
                    append(PromptTags.wrap("soul", listOf("field" to "body"), body.lines().filterNot(::containsInjectionPattern).joinToString("\n"))).append("\n\n")
                }
            }
                if (style.isNotEmpty()) {
                    append("Response style (from SOUL.md `style` — apply to every reply unless the user explicitly asks otherwise; if it prescribes a reply language, it overrides the default match-the-user's-language rule):\n")
                    append(PromptTags.wrap("soul", listOf("field" to "style"), style)).append("\n\n")
                }
            append(PERSONA_EDIT_GUIDANCE)
        }
    }
}
