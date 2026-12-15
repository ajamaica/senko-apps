package com.usesenko.app.ui.chat.blocks.agenda

import android.content.Context
import com.usesenko.app.ui.chat.blocks.checklist.ChecklistTicks
import com.usesenko.app.ui.chat.blocks.checklist.StringStore
import org.json.JSONObject

/** A draft already added to the calendar; [id] is the created event's id when the output had one. */
data class AgendaAddedRecord(val id: String?)

/**
 * Drafts already added to the calendar, so a reopened chat (or a restarted process) shows "Added ✓" instead of
 * offering a duplicate. Keyed by SHA-256 of the block body (parity with iOS `AgendaAddedStore`).
 * Contract: src/shared/blocks/agenda/README.md ("Card").
 */
interface AgendaAddedStore {
    /** null when this draft was never added. */
    fun added(body: String): AgendaAddedRecord?
    fun setAdded(body: String, id: String?)
}

/**
 * `{sha256(body): {"a": useCounter, "id"?: eventId}}`, at most [MAX_BLOCKS] drafts (LRU), with the same
 * monotonic-counter recency as `JsonChecklistTickStore`.
 */
class JsonAgendaAddedStore(private val backing: StringStore) : AgendaAddedStore {

    private fun load(): JSONObject = backing.read()?.let { runCatching { JSONObject(it) }.getOrNull() } ?: JSONObject()

    private fun JSONObject.use(key: String): Long = optJSONObject(key)?.optLong("a") ?: 0L

    private fun JSONObject.latest(): Long = keys().asSequence().maxOfOrNull { use(it) } ?: 0L

    @Synchronized
    override fun added(body: String): AgendaAddedRecord? {
        val all = load()
        val entry = all.optJSONObject(ChecklistTicks.blockKey(body)) ?: return null
        val latest = all.latest()
        if (entry.optLong("a") != latest) { // reading counts as use
            entry.put("a", latest + 1)
            backing.write(all.toString())
        }
        return AgendaAddedRecord(if (entry.has("id")) entry.optString("id") else null)
    }

    @Synchronized
    override fun setAdded(body: String, id: String?) {
        val all = load()
        val key = ChecklistTicks.blockKey(body)
        val entry = JSONObject().put("a", all.latest() + 1)
        if (id != null) entry.put("id", id)
        all.put(key, entry)
        val extra = all.length() - MAX_BLOCKS
        if (extra > 0) {
            all.keys().asSequence().toList()
                .filter { it != key }
                .sortedBy { all.use(it) }
                .take(extra)
                .forEach { all.remove(it) }
        }
        backing.write(all.toString())
    }

    companion object {
        const val MAX_BLOCKS = 500
        private const val PREFS = "senko_agenda_added"
        private const val KEY = "added_v1"

        @Volatile private var instance: AgendaAddedStore? = null

        /** App-wide store backed by private SharedPreferences. */
        fun get(context: Context): AgendaAddedStore = instance ?: synchronized(this) {
            instance ?: run {
                val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                JsonAgendaAddedStore(object : StringStore {
                    override fun read(): String? = prefs.getString(KEY, null)
                    override fun write(value: String) { prefs.edit().putString(KEY, value).apply() }
                })
            }.also { instance = it }
        }
    }
}
