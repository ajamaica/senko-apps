package com.usesenko.app.ui.chat.engine.actions

import com.usesenko.app.data.db.MessageEntity
import com.usesenko.app.ui.chat.core.ChatDisplayText
import org.json.JSONArray
import org.json.JSONObject

/**
 * Reading stored message rows for the rewinding actions (edit, retry,
 * delete from here, rerun from a tool block).
 *
 * The chat list and the stored rows do not line up one to one: tool results,
 * reminder rows and merged assistant rounds have no bubble of their own. A UI
 * user message is matched to its stored row by ordinal instead: the k-th user
 * bubble is the k-th "visible" user row.
 */
internal object StoredTurns {

    private const val REMINDER_OPEN = "<system-reminder>"

    /** Which rows count as a user bubble when anchoring. */
    enum class VisibilityRule {
        /** Retry and delete: any non-blank, non-reminder text part. */
        ANY_TEXT,

        /** Edit: as [ANY_TEXT], but an attached-files block alone does not count. */
        WITHOUT_ATTACHED_FILES,
    }

    /**
     * True when [row] is a user row the chat shows as a bubble. A row whose
     * parts cannot be read counts as shown.
     */
    fun isVisibleUserRow(row: MessageEntity, rule: VisibilityRule): Boolean {
        if (row.role != "user") return false
        val parts = try {
            JSONArray(row.partsJson)
        } catch (_: Exception) {
            return true
        }
        for (i in 0 until parts.length()) {
            // An element that is not an object is never skipped: the chat list
            // shows such a row as a user bubble, so it must anchor too.
            val part = parts.opt(i) as? JSONObject ?: return true
            if (part.optString("type") != "text") continue
            val value = part.optString("value", "")
            if (value.trimStart().startsWith(REMINDER_OPEN)) continue
            val judged = when (rule) {
                VisibilityRule.ANY_TEXT -> value
                VisibilityRule.WITHOUT_ATTACHED_FILES -> ChatDisplayText.withoutAttachedFiles(value)
            }
            if (judged.isNotBlank()) return true
        }
        return false
    }

    /** The [ordinal]-th visible user row (0-based) in sort order, or null. */
    fun anchorRow(rows: List<MessageEntity>, ordinal: Int, rule: VisibilityRule): MessageEntity? {
        if (ordinal < 0) return null
        var seen = 0
        for (row in rows.sortedBy { it.sortOrder }) {
            if (!isVisibleUserRow(row, rule)) continue
            if (seen == ordinal) return row
            seen++
        }
        return null
    }

    /** Where a tool call sits in the store: its row and the index of its part. */
    data class ToolCallLocation(val row: MessageEntity, val partIndex: Int)

    /**
     * The first assistant row, in sort order, holding a `toolUse` part for
     * [toolUseId]. Rows that cannot be read are skipped.
     */
    fun findToolCall(rows: List<MessageEntity>, toolUseId: String): ToolCallLocation? {
        for (row in rows.sortedBy { it.sortOrder }) {
            if (row.role != "assistant") continue
            val parts = try {
                JSONArray(row.partsJson)
            } catch (_: Exception) {
                continue
            }
            for (i in 0 until parts.length()) {
                val part = parts.optJSONObject(i) ?: continue
                if (part.optString("type") != "toolUse") continue
                if (part.optJSONObject("value")?.optString("toolUseId") == toolUseId) {
                    return ToolCallLocation(row, i)
                }
            }
        }
        return null
    }

    /** [partsJson] cut to its first [count] parts, in order. */
    fun leadingParts(partsJson: String, count: Int): String {
        val source = JSONArray(partsJson)
        val kept = JSONArray()
        for (i in 0 until minOf(count, source.length())) kept.put(source.get(i))
        return kept.toString()
    }
}
