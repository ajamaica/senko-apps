package com.usesenko.app.ui.chat

import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID

/** Activity identity is independent of its editable body and preview. */
data class MemoryToolRecord(
    val title: String,
    val isWrite: Boolean,
    val preview: String,
    val output: String,
    val writtenContent: String? = null,
    val keywords: String? = null,
    val id: String = UUID.randomUUID().toString(),
)

internal data class MemoryContextFile(val name: String, val text: String, val daysAgo: Int? = null) {
    val lines: Int get() = if (text.isBlank()) 0 else text.lines().size
    val available: Int get() = if (daysAgo == null) lines else minOf(200, lines)
}

internal fun memoryContextFiles(read: (String) -> String, now: Date = Date()): List<MemoryContextFile> {
    val date = SimpleDateFormat("yyyy-MM-dd", Locale.US)
    val fixed = listOf("SOUL.md", "GLOBAL.md").map { MemoryContextFile(it, read(it).takeUnless(String::isBlank) ?: "") }
    val daily = (0..1).mapNotNull { offset ->
        val name = date.format(Date(now.time - offset * 86_400_000L)) + ".md"
        read(name).takeUnless(String::isBlank)?.let { MemoryContextFile(name, it, offset) }
    }
    return fixed + daily
}

/** Immutable navigation/draft state, held by the Compose sheet. */
internal data class MemoryInspectorState(
    val selection: Selection? = null,
    val draft: String? = null,
    val savedGeneration: Int = 0,
) {
    sealed interface Selection {
        data class File(val value: MemoryContextFile) : Selection
        data class Activity(val id: String) : Selection
    }
    fun record(records: List<MemoryToolRecord>): MemoryToolRecord? =
        (selection as? Selection.Activity)?.let { selected -> records.firstOrNull { it.id == selected.id } }
    fun begin(records: List<MemoryToolRecord>): MemoryInspectorState {
        val body = when (val selected = selection) {
            is Selection.File -> selected.value.text
            is Selection.Activity -> record(records)?.takeIf { it.isWrite }?.writtenContent
            null -> null
        }
        return copy(draft = body)
    }
    fun back(): MemoryInspectorState = if (draft != null) copy(draft = null) else copy(selection = null)
    fun saved(): MemoryInspectorState {
        val text = draft ?: return this
        val updated = (selection as? Selection.File)?.let { Selection.File(it.value.copy(text = text)) } ?: selection
        return copy(selection = updated, draft = null, savedGeneration = savedGeneration + 1)
    }
}
