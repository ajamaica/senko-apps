package com.usesenko.app.ui.chat.blocks.choices

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.ui.chat.blocks.lenientList
import com.usesenko.app.ui.chat.blocks.trimmedTruncated
import org.json.JSONObject

data class ChoiceOption(val label: String, val send: String)

/** Parsed ```choices fenced block. Contract: src/shared/blocks/choices/README.md. */
data class ChoicesBlock(val prompt: String?, val options: List<ChoiceOption>, val multi: Boolean) {

    /** What the card sends for the chosen options: their `send` values in option order, joined with "; ". */
    fun textFor(indices: Set<Int>): String =
        indices.sorted().filter { it in options.indices }.joinToString("; ") { options[it].send }

    companion object {
        const val MAX_BYTES = 4096; const val MAX_OPTIONS = 6; const val MAX_PROMPT = 200
        const val MAX_LABEL = 40; const val MAX_SEND = 500

        fun parse(text: String): ChoicesBlock? {
            if (text.toByteArray(Charsets.UTF_8).size > MAX_BYTES) return null
            val o = runCatching { JSONObject(text.trim()) }.getOrNull() ?: return null
            val options = o.optJSONArray("options").lenientList(MAX_OPTIONS) { item ->
                val opt = item as? JSONObject ?: return@lenientList null
                val label = (opt.opt("label") as? String)?.trimmedTruncated(MAX_LABEL)
                    ?: return@lenientList null
                val send = (opt.opt("send") as? String)?.trimmedTruncated(MAX_SEND) ?: label
                ChoiceOption(label, send)
            }
            if (options.isEmpty()) return null
            val prompt = (o.opt("prompt") as? String)?.trimmedTruncated(MAX_PROMPT)
            return ChoicesBlock(prompt, options, o.opt("multi") as? Boolean ?: false)
        }
    }
}

/** Which options a choices card sent, per card instance (message id + block body), for this app session. */
object ChoicesLockStore {
    const val MAX_ENTRIES = 200
    private val entries = LinkedHashMap<String, Set<Int>>()

    fun key(messageId: String?, body: String): String = "${messageId.orEmpty()}\u0000$body"

    @Synchronized fun selection(key: String): Set<Int>? = entries[key]

    @Synchronized fun lock(key: String, selection: Set<Int>) {
        entries[key] = selection // an existing key keeps its insertion position
        while (entries.size > MAX_ENTRIES) entries.remove(entries.keys.first())
    }

    /** Tests only. */
    @Synchronized internal fun reset() = entries.clear()
}

/** Selection and lock state of one choices card. [send] returns true when the prompt was sent. */
class ChoicesController(
    val block: ChoicesBlock,
    private val storeKey: String,
    private val send: suspend (String) -> Boolean,
) {
    private val saved = ChoicesLockStore.selection(storeKey)
    var selected: Set<Int> by mutableStateOf(saved ?: emptySet())
        private set
    var locked: Boolean by mutableStateOf(saved != null)
        private set
    /** Options being sent right now (progress indicator); empty when idle. */
    var pending: Set<Int> by mutableStateOf(emptySet())
        private set
    val sending: Boolean get() = pending.isNotEmpty()

    /** Single select: sends the option. Multi select: toggles it. */
    suspend fun tap(index: Int) {
        if (locked || sending || index !in block.options.indices) return
        if (block.multi) selected = if (index in selected) selected - index else selected + index
        else submit(setOf(index))
    }

    suspend fun sendSelected() {
        if (block.multi && selected.isNotEmpty()) submit(selected)
    }

    private suspend fun submit(indices: Set<Int>) {
        if (locked || sending) return
        pending = indices
        val ok = try { send(block.textFor(indices)) } finally { pending = emptySet() }
        if (!ok) return
        selected = indices
        locked = true
        ChoicesLockStore.lock(storeKey, indices)
    }
}

/** Fixed layout of a choices card (dp); the height is computed from the block, never re-measured. */
object ChoicesLayout {
    const val PADDING = 12; const val SPACING = 6; const val ROW_HEIGHT = 48; const val SEND_HEIGHT = 40
    const val ERROR_HEIGHT = 18; const val PROMPT_LINE_HEIGHT = 20; const val PROMPT_CHARS_PER_LINE = 36
    const val MAX_PROMPT_LINES = 3

    fun promptHeightDp(prompt: String?): Int = if (prompt == null) 0 else
        PROMPT_LINE_HEIGHT * ((prompt.codePointCount(0, prompt.length) + PROMPT_CHARS_PER_LINE - 1) / PROMPT_CHARS_PER_LINE).coerceIn(1, MAX_PROMPT_LINES)

    fun cardHeightDp(block: ChoicesBlock): Int {
        val items = (if (block.prompt == null) 0 else 1) + block.options.size + (if (block.multi) 1 else 0) + 1
        return PADDING * 2 + promptHeightDp(block.prompt) + block.options.size * ROW_HEIGHT +
            (if (block.multi) SEND_HEIGHT else 0) + ERROR_HEIGHT + SPACING * (items - 1)
    }
}
