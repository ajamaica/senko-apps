package com.usesenko.app.ui.chat.engine.context

import com.usesenko.app.data.db.CompactMarkerEntity
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.ui.chat.ChatMessage

/**
 * Which part of the history one compaction folds, and what it does to the
 * message list. Only stored entries can anchor a marker: the marker points
 * at a stored message id, and entries not yet stored stay out of the fold.
 */
internal object CompactRange {

    /** The entry the fold ends on: the nearest one at or before [from] (default: the last) that has an id; -1 when none has. */
    fun anchor(history: List<LLMMessage>, from: Int? = null): Int {
        if (history.isEmpty()) return -1
        var index = (from ?: history.lastIndex).coerceIn(0, history.lastIndex)
        while (index >= 0 && MarkerCut.present(history[index].dbMessageId) == null) index--
        return index
    }

    /**
     * Where the fold starts: after a version 2 marker's last folded entry, at
     * a version 1 marker's first kept entry (the first entry with that id),
     * else at the start.
     */
    fun start(history: List<LLMMessage>, marker: CompactMarkerEntity?): Int {
        if (marker == null) return 0
        // The range starts at the first occurrence of the marker's id, unlike the request view.
        return when (val cut = MarkerCut.of(history, marker, anchorOccurrence = MarkerCut.Occurrence.FIRST)) {
            is MarkerCut.AfterAnchor -> cut.anchor + 1
            is MarkerCut.FromKept -> cut.from
            // A version 1 marker with only a last folded id does not move the range start.
            is MarkerCut.AfterFolded, is MarkerCut.Unresolved -> 0
        }
    }

    /**
     * The anchor checked against the stored ids: the nearest entry at or
     * before [anchor] whose id is stored. [stored] null or empty (the store
     * could not be read, or holds nothing) trusts [anchor]. -1 when no entry is stored.
     */
    fun storedAnchor(history: List<LLMMessage>, anchor: Int, stored: Set<String>?): Int {
        if (stored.isNullOrEmpty()) return anchor
        var index = anchor
        while (index >= 0) {
            val id = MarkerCut.present(history[index].dbMessageId)
            if (id != null && id in stored) return index
            index--
        }
        return -1
    }

    /** A row of the list that a compaction notice or divider added. */
    fun isCompactRow(message: ChatMessage): Boolean =
        message.role == "system" && message.toolBlocks.firstOrNull()?.toolName == "compact"

    /** The list without compact rows, the folded rows greyed, and the number of rows the divider reports. */
    data class Greyed(val messages: List<ChatMessage>, val count: Int)

    /**
     * Every compact row goes. Non-system rows up to the first row with
     * [anchorId] are greyed; the count runs to the last such row. With no
     * such row, every non-system row is greyed and counted.
     */
    fun grey(messages: List<ChatMessage>, anchorId: String): Greyed {
        val rows = messages.filterNot(::isCompactRow)
        val first = rows.indexOfFirst { it.id == anchorId }
        val last = rows.indexOfLast { it.id == anchorId }
        val greyUpTo = if (first < 0) rows.lastIndex else first
        val countUpTo = if (last < 0) rows.lastIndex else last
        val greyed = rows.mapIndexed { index, row ->
            if (index <= greyUpTo && row.role != "system" && !row.isCompactedHistory) row.copy(isCompactedHistory = true) else row
        }
        return Greyed(greyed, rows.take(countUpTo + 1).count { it.role != "system" })
    }
}
