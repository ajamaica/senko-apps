package com.usesenko.app.ui.chat.blocks.checklist

import com.usesenko.app.ui.chat.blocks.agenda.CalendarBlockDates
import com.usesenko.app.ui.chat.blocks.agenda.blockVersionIsV1
import com.usesenko.app.ui.chat.blocks.lenientList
import com.usesenko.app.ui.chat.blocks.parseLenientDate
import com.usesenko.app.ui.chat.blocks.strictJsonObject
import com.usesenko.app.ui.chat.blocks.trimmedTruncated
import org.json.JSONArray
import org.json.JSONObject
import java.time.ZoneId

data class ChecklistItem(
    val id: String?,
    val title: String,
    val done: Boolean,
    val dueMs: Long?,
    /** `due` was written as `YYYY-MM-DD`: cards show a date without a time. */
    val dueDateOnly: Boolean = false,
)

/**
 * Parsed ```checklist fenced block. Contract and limits: src/shared/blocks/checklist/README.md.
 * Android has no reminders command, so every checklist is ticked locally here.
 */
data class ChecklistBlock(val title: String?, val source: String?, val list: String?, val items: List<ChecklistItem>) {

    /** The JSON between the fences; a date-only `due` is written back as `YYYY-MM-DD`. */
    internal fun body(zone: ZoneId = ZoneId.systemDefault()): String {
        val o = JSONObject().put("v", 1).put("items", JSONArray(items.map { i ->
            JSONObject().put("title", i.title).put("done", i.done).also { j ->
                i.id?.let { j.put("id", it) }
                i.dueMs?.let { j.put("due", if (i.dueDateOnly) CalendarBlockDates.day(it, zone) else CalendarBlockDates.format(it, zone)) }
            }
        }))
        title?.let { o.put("title", it) }
        source?.let { o.put("source", it) }
        list?.let { o.put("list", it) }
        return o.toString().replace("\\/", "/")
    }

    fun fencedMarkdown(zone: ZoneId = ZoneId.systemDefault()): String = "```checklist\n${body(zone)}\n```"

    companion object {
        const val LANGUAGE = "checklist"
        const val MAX_BYTES = 16384
        const val MAX_ITEMS = 50
        const val INLINE_ITEMS = 12
        const val MAX_TITLE = 120
        const val MAX_BLOCK_TITLE = 80
        const val REMINDERS_SOURCE = "apple-reminders"

        fun parse(text: String, zone: ZoneId = ZoneId.systemDefault()): ChecklistBlock? {
            val o = strictJsonObject(text, MAX_BYTES) ?: return null
            if (!blockVersionIsV1(o)) return null
            val raw = o.opt("items") as? JSONArray ?: return null
            // Order matters: drop non-objects and invalid items first, then cap.
            val items = raw.lenientList(MAX_ITEMS) { (it as? JSONObject)?.let { j -> itemFrom(j, zone) } }
            if (items.isEmpty()) return null
            return ChecklistBlock(
                title = (o.opt("title") as? String)?.trimmedTruncated(MAX_BLOCK_TITLE),
                source = (o.opt("source") as? String)?.takeIf { it == REMINDERS_SOURCE },
                list = (o.opt("list") as? String)?.trimmedTruncated(MAX_BLOCK_TITLE),
                items = items,
            )
        }

        private fun itemFrom(j: JSONObject, zone: ZoneId): ChecklistItem? {
            val title = (j.opt("title") as? String)?.trimmedTruncated(MAX_TITLE) ?: return null
            val dueText = j.opt("due") as? String
            val due = dueText?.let { CalendarBlockDates.parse(it, zone) }
            return ChecklistItem(
                id = (j.opt("id") as? String)?.takeIf { it.isNotEmpty() },
                title = title,
                done = j.opt("done") as? Boolean ?: false,
                dueMs = due,
                dueDateOnly = due != null && parseLenientDate(dueText!!) != null,
            )
        }
    }
}

object ChecklistState {
    /** Tick state shown first: a stored tick overrides the item's `done`. */
    fun initial(block: ChecklistBlock, overrides: Map<Int, Boolean>): List<Boolean> =
        block.items.mapIndexed { i, item -> overrides[i] ?: item.done }
}

/** Fixed card heights (dp), computed once from the parsed block. */
object ChecklistLayout {
    const val HEADER_DP = 40
    const val ROW_DP = 44
    const val MORE_DP = 32
    const val BOTTOM_DP = 8

    fun cardHeightDp(block: ChecklistBlock): Int {
        val rows = minOf(block.items.size, ChecklistBlock.INLINE_ITEMS)
        val more = if (block.items.size > ChecklistBlock.INLINE_ITEMS) MORE_DP else 0
        return HEADER_DP + ROW_DP * rows + more + BOTTOM_DP
    }
}
