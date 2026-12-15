package com.usesenko.app.ui.editor.host

import com.usesenko.app.agent.PromptTags
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage

/** Attaches the editor's current-state note to the latest user message for one request, leaving stored history alone. */
object EditorContextNote {
    const val OPEN = "<senko-editor-context>"
    const val CLOSE = "</senko-editor-context>"

    private val forgedMarker = Regex("<(?=/?senko-editor-context\\b)", RegexOption.IGNORE_CASE)

    /** True for the trailing message [apply] adds after a tool-result turn. */
    fun isNoteOnly(message: LLMMessage): Boolean {
        if (message.role != LLMMessage.Role.USER || message.contentParts.size != 1) return false
        val part = message.contentParts[0] as? AgentContentPart.Text ?: return false
        return isNoteText(part.text)
    }

    /** True for the text part [apply] adds: the whole wrapped note. */
    fun isNoteText(text: String): Boolean = text.startsWith("\n\n$OPEN\n") && text.endsWith("\n$CLOSE")

    /**
     * The note is editor text, not the app's: a `<system-reminder` in it is
     * neutralised like tool output, and so is any marker that would close or
     * reopen the wrapper.
     */
    fun sanitize(note: String): String = PromptTags.neutralizeReminders(note).let {
        if (it.contains("senko-editor-context", ignoreCase = true)) forgedMarker.replace(it, "&lt;") else it
    }

    /**
     * Returns a copy of [history] with the note appended to the last user message.
     * When that message carries tool results, the note goes in a new trailing user
     * message instead (Chat Completions encodes a tool-result turn as tool items only).
     * An empty note, or no user message, changes nothing.
     */
    fun apply(note: String, history: List<LLMMessage>): List<LLMMessage> {
        if (note.isEmpty()) return history
        val idx = history.indexOfLast { it.role == LLMMessage.Role.USER }
        if (idx < 0) return history
        val text = "\n\n$OPEN\n${sanitize(note)}\n$CLOSE"
        val target = history[idx]
        val out = history.toMutableList()
        if (target.contentParts.any { it is AgentContentPart.ToolResult }) {
            out.add(idx + 1, LLMMessage(LLMMessage.Role.USER, text, contentParts = listOf(AgentContentPart.Text(text))))
        } else {
            out[idx] = target.copy(
                content = target.content + text,
                contentParts = if (target.contentParts.isEmpty()) target.contentParts else target.contentParts + AgentContentPart.Text(text),
            )
        }
        return out
    }
}
