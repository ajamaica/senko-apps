package com.usesenko.app.ui.chat.engine.context

import com.usesenko.app.data.db.CompactMarkerEntity
import com.usesenko.app.data.model.LLMMessage

/**
 * Where a compact marker cuts the history. One reading for the request view,
 * the offloader and the next compaction's range, which differ only in the
 * occurrence they take when an id appears twice:
 *
 * - a version 2 marker's anchor (`lastCompactedMessageId`) is its **last**
 *   occurrence for the request and the offloader, its **first** for the range
 *   start ([anchorOccurrence]);
 * - a version 1 marker's first kept id (`firstKeptMessageId`, else
 *   `boundaryMessageId`) is always its **first** occurrence;
 * - a version 1 marker with neither cuts after the **last** entry with its
 *   `lastCompactedMessageId`.
 *
 * Null and empty ids both count as absent.
 */
internal object MarkerCut {

    enum class Occurrence { FIRST, LAST }

    sealed interface Cut

    /** Version 2: the summary covers everything up to [anchor]. */
    data class AfterAnchor(val anchor: Int) : Cut

    /** Version 1: the request keeps the history from [from] on. */
    data class FromKept(val from: Int) : Cut

    /** Version 1 without a kept id: the request keeps what follows [folded] (-1 when the id is absent or not found). */
    data class AfterFolded(val folded: Int) : Cut

    /** The marker's id is not in the history (a version 2 anchor, or a version 1 kept id). */
    data class Unresolved(val id: String?) : Cut

    fun present(id: String?): String? = id?.takeIf { it.isNotEmpty() }

    fun of(history: List<LLMMessage>, marker: CompactMarkerEntity, anchorOccurrence: Occurrence = Occurrence.LAST): Cut {
        if (marker.version >= 2) {
            val id = present(marker.lastCompactedMessageId) ?: return Unresolved(null)
            val anchor = when (anchorOccurrence) {
                Occurrence.FIRST -> history.indexOfFirst { it.dbMessageId == id }
                Occurrence.LAST -> history.indexOfLast { it.dbMessageId == id }
            }
            return if (anchor < 0) Unresolved(id) else AfterAnchor(anchor)
        }
        val kept = present(marker.firstKeptMessageId) ?: present(marker.boundaryMessageId)
        if (kept != null) {
            val from = history.indexOfFirst { it.dbMessageId == kept }
            return if (from < 0) Unresolved(kept) else FromKept(from)
        }
        val folded = present(marker.lastCompactedMessageId)?.let { id -> history.indexOfLast { it.dbMessageId == id } } ?: -1
        return AfterFolded(folded)
    }
}
