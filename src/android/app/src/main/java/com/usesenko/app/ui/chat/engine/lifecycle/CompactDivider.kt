package com.usesenko.app.ui.chat.engine.lifecycle

import com.usesenko.app.data.db.CompactMarkerEntity
import com.usesenko.app.data.db.MessageEntity
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ChatMessage

/**
 * Where the compaction divider goes when a chat opens, which bubbles above it
 * are grayed, and whether the marker needs healing because its anchor row is
 * gone from the list.
 *
 * A marker points at the conversation in one of two ways: the first message
 * kept after the summary (or, in older markers, the boundary message), or
 * the last message that went into the summary. A bubble "holds" a stored row
 * when the row id is its own id or one of its source ids (a bubble can merge
 * several rows).
 */
internal object CompactDivider {

    /**
     * @property messages the bubbles with the divider inserted and earlier ones grayed.
     * @property healedMarker the repaired marker to save and use, or null when
     *   the marker was usable as it was (or could not be repaired).
     */
    data class Placement(val messages: List<ChatMessage>, val healedMarker: CompactMarkerEntity?)

    /**
     * @param rows the stored rows the bubbles came from, in sort order.
     * @param historyRowIds row ids of the model history entries built from those rows.
     * @param countLabel the divider text for a number of compacted bubbles.
     */
    fun place(
        bubbles: List<ChatMessage>,
        marker: CompactMarkerEntity,
        rows: List<MessageEntity>,
        historyRowIds: Set<String>,
        countLabel: (Int) -> String,
    ): Placement {
        var healed: CompactMarkerEntity? = null
        val at = anchoredIndex(bubbles, marker) ?: run {
            val row = healingRow(marker, rows, historyRowIds)
            val holder = row?.let { r -> bubbles.indexOfLast { holds(it, r.id) } } ?: -1
            if (holder < 0) {
                0
            } else {
                healed = healedCopy(marker, row!!.id)
                holder + 1
            }
        }
        return Placement(withDivider(bubbles, at, healed ?: marker, countLabel), healed)
    }

    private fun holds(bubble: ChatMessage, rowId: String): Boolean =
        bubble.id == rowId || rowId in bubble.sourceDbIds

    /** Divider index from the marker's own anchor, or null when no bubble holds it. */
    private fun anchoredIndex(bubbles: List<ChatMessage>, marker: CompactMarkerEntity): Int? {
        val kept = marker.firstKeptMessageId?.ifEmpty { null } ?: marker.boundaryMessageId?.ifEmpty { null }
        if (kept != null) {
            return bubbles.indexOfFirst { holds(it, kept) }.takeIf { it >= 0 }
        }
        val last = marker.lastCompactedMessageId?.ifEmpty { null } ?: return null
        return bubbles.indexOfLast { holds(it, last) }.takeIf { it >= 0 }?.plus(1)
    }

    /** The newest row written before the marker that the model history still has. */
    private fun healingRow(marker: CompactMarkerEntity, rows: List<MessageEntity>, historyRowIds: Set<String>): MessageEntity? =
        rows.lastOrNull { row ->
            row.createdAt < marker.createdAt && (historyRowIds.isEmpty() || row.id in historyRowIds)
        }

    /** [marker] re-anchored on [rowId] as a version 2 "last compacted" marker. */
    private fun healedCopy(marker: CompactMarkerEntity, rowId: String): CompactMarkerEntity = marker.copy(
        version = 2,
        lastCompactedMessageId = rowId,
        firstKeptMessageId = null,
        boundaryMessageId = null,
        uiBoundarySortOrder = null,
        firstKeptSortOrder = Int.MAX_VALUE,
    )

    private fun withDivider(
        bubbles: List<ChatMessage>,
        at: Int,
        marker: CompactMarkerEntity,
        countLabel: (Int) -> String,
    ): List<ChatMessage> {
        val above = bubbles.subList(0, at)
        val compacted = above.count { it.role != "system" }
        val divider = ChatMessage(
            id = "compact-divider-msg-${marker.id}",
            role = "system",
            content = "",
            toolBlocks = listOf(
                AssistantBlock(
                    id = "compact-divider-${marker.id}",
                    kind = "info",
                    content = countLabel(compacted),
                    toolName = "compact",
                    toolArgs = marker.summary,
                ),
            ),
        )
        val grayed = above.map { bubble ->
            if (bubble.role == "system" || bubble.isCompactedHistory) bubble else bubble.copy(isCompactedHistory = true)
        }
        return grayed + divider + bubbles.subList(at, bubbles.size)
    }
}
