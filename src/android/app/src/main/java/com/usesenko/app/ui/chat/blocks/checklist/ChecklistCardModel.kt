package com.usesenko.app.ui.chat.blocks.checklist

import androidx.compose.runtime.mutableStateListOf

/** Tick state of one checklist card. Android always ticks locally: no command, whatever the block's `source`. */
class ChecklistTickModel(block: ChecklistBlock, private val body: String, private val store: ChecklistTickStore) {
    val done = mutableStateListOf<Boolean>().apply { addAll(ChecklistState.initial(block, store.overrides(body))) }

    val doneCount: Int get() = done.count { it }

    fun toggle(index: Int) {
        if (index !in done.indices) return
        val value = !done[index]
        done[index] = value
        store.set(body, index, value)
    }
}

object ChecklistFormat {
    /** Due line for an item: date only when `due` was written as a date, date and time otherwise; null without a due. */
    fun dueText(item: ChecklistItem, formatDate: (Long) -> String, formatDateTime: (Long) -> String): String? {
        val due = item.dueMs ?: return null
        return if (item.dueDateOnly) formatDate(due) else formatDateTime(due)
    }
}
