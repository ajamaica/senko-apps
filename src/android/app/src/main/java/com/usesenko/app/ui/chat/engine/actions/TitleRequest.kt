package com.usesenko.app.ui.chat.engine.actions

import com.usesenko.app.data.db.FolderEntity
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.core.ChatDisplayText
import com.usesenko.app.ui.chat.titleConversationBlock
import com.usesenko.app.ui.chat.titleLanguageDirective
import org.json.JSONObject

/** The wire side of automatic chat titles: the request text and reading the reply. */
internal object TitleRequest {

    const val UNTITLED = "New Chat"

    private const val TRANSCRIPT_LINE_MAX = 200
    private const val FIRST_LINE_TITLE_MAX = 50
    private const val FALLBACK_TITLE_MAX = 30

    private const val INSTRUCTION =
        "Based on the following conversation, generate a short title (max 6 words) that captures the topic. " +
            "Also pick a task category from: code, writing, research, analysis, creative, chat, math, translation, " +
            "health, finance, travel, education, design, productivity, support, other."
    private const val JSON_ONLY = "You MUST respond with valid JSON only. Example:\n"
    private const val EXAMPLE = "{\"title\": \"Debug Login Page Issue\", \"category\": \"code\"}"
    private const val EXAMPLE_WITH_FOLDER = "{\"title\": \"Debug Login Page Issue\", \"category\": \"code\", \"folder\": null}"

    /** Limits on the group list offered to the model. */
    data class GroupLimits(val maxGroups: Int, val nameMax: Int, val descriptionMax: Int)

    /**
     * Existing groups as offered in the prompt, newest first: names and
     * descriptions made prompt-safe, empty names dropped, names that collide
     * ignoring case left out entirely, at most [GroupLimits.maxGroups].
     */
    fun offeredGroups(folders: List<FolderEntity>, limits: GroupLimits): List<String> {
        val rendered = folders.mapNotNull { folder ->
            val name = ChatViewModel.promptSafe(folder.name, limits.nameMax)
            if (name.isEmpty()) return@mapNotNull null
            val description = folder.description?.let { ChatViewModel.promptSafe(it, limits.descriptionMax) }.orEmpty()
            name to description
        }
        val nameCounts = rendered.groupingBy { it.first.lowercase() }.eachCount()
        return rendered
            .filter { nameCounts.getValue(it.first.lowercase()) == 1 }
            .take(limits.maxGroups)
            .map { (name, description) -> if (description.isEmpty()) "\"$name\"" else "\"$name\" — $description" }
    }

    /**
     * The transcript to title: the first user message and first non-blank
     * assistant reply, plus the last of each when the chat has several user
     * messages. Null when there is no user message.
     */
    fun transcript(messages: List<ChatMessage>): String? {
        val users = messages.filter { it.role == "user" }
        val firstUser = users.firstOrNull() ?: return null
        val answers = messages.filter { it.role == "assistant" && it.content.isNotBlank() }
        val lines = StringBuilder()
        fun line(speaker: String, text: String?) {
            if (text != null) lines.append(speaker).append(": ").append(text.take(TRANSCRIPT_LINE_MAX)).append('\n')
        }
        line("User", firstUser.content)
        line("Assistant", answers.firstOrNull()?.content)
        if (users.size > 1) {
            line("User", users.last().content)
            line("Assistant", answers.lastOrNull()?.content)
        }
        return lines.toString()
    }

    /** The single user message sent to the title model. */
    fun prompt(transcript: String, groups: List<String>): String = buildString {
        append(INSTRUCTION).append("\n\n")
        if (groups.isNotEmpty()) {
            append("The user organizes chats into groups. Existing groups: [")
            append(groups.joinToString("; "))
            append("]. If this conversation clearly belongs to one of these groups, set \"folder\" to that exact group name. ")
            append("If it does not clearly match any group, or you are unsure, set \"folder\" to null. ")
            append("Never invent a new group name.\n\n")
        }
        append(titleLanguageDirective().removePrefix("\n\n")).append("\n\n")
        append(JSON_ONLY).append(if (groups.isEmpty()) EXAMPLE else EXAMPLE_WITH_FOLDER).append("\n\n")
        append(titleConversationBlock(transcript))
    }

    /** Reads a title reply: JSON, fenced JSON, loose key matches, or its first line. Null when unusable. */
    fun parseReply(reply: String): ChatViewModel.TitleGenResult? {
        var body = reply.trim()
        body = when {
            body.startsWith("```json") -> body.removePrefix("```json")
            body.startsWith("```") -> body.removePrefix("```")
            else -> body
        }
        body = body.removeSuffix("```").trim()

        parseJson(body)?.let { return it }

        val looseTitle = looseValue(body, "title")
        if (looseTitle != null) {
            // A match that trims to empty is an empty title: unusable, and the
            // first line is not tried (T9, T27).
            if (looseTitle.isEmpty()) return null
            return ChatViewModel.TitleGenResult(
                title = looseTitle,
                category = looseValue(body, "category")?.ifEmpty { null },
                folder = looseValue(body, "folder")?.ifEmpty { null }?.takeUnless { it.equals("null", ignoreCase = true) },
            )
        }

        val firstLine = body.lineSequence().firstOrNull().orEmpty().trim().take(FIRST_LINE_TITLE_MAX)
        return if (firstLine.isEmpty()) null else ChatViewModel.TitleGenResult(firstLine, null, null)
    }

    private fun parseJson(body: String): ChatViewModel.TitleGenResult? {
        val json = try {
            JSONObject(body)
        } catch (_: Exception) {
            return null
        }
        val title = stringField(json, "title") ?: return null
        val folder = stringField(json, "folder")?.takeUnless { it.equals("null", ignoreCase = true) }
        return ChatViewModel.TitleGenResult(title, stringField(json, "category"), folder)
    }

    /** A trimmed non-empty value of [key]; JSON null and absent keys give null. */
    private fun stringField(json: JSONObject, key: String): String? {
        val raw = json.opt(key)
        if (raw == null || raw == JSONObject.NULL) return null
        return raw.toString().trim().ifEmpty { null }
    }

    /** The trimmed loose match for [key] (possibly empty), or null when the pattern does not match. */
    private fun looseValue(body: String, key: String): String? =
        Regex("\"$key\"\\s*:\\s*\"([^\"]+)\"").find(body)?.groupValues?.get(1)?.trim()

    /**
     * Title made from the first user message: attached files removed,
     * whitespace folded, cut to 30 characters with an ellipsis. Empty when
     * nothing is left.
     */
    fun fallbackTitle(firstUserText: String): String {
        val folded = ChatDisplayText.withoutAttachedFiles(firstUserText).replace(Regex("\\s+"), " ").trim()
        return if (folded.length > FALLBACK_TITLE_MAX) folded.take(FALLBACK_TITLE_MAX).trimEnd() + "…" else folded
    }
}
