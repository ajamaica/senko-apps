package com.usesenko.app.ui.chat.blocks.checklist

import android.content.Context
import org.json.JSONObject
import java.security.MessageDigest

/** Local tick state for checklists. Contract: src/shared/blocks/checklist/README.md ("Ticking"). */
interface ChecklistTickStore {
    /** Stored ticks for this block body: item index → done. */
    fun overrides(body: String): Map<Int, Boolean>
    fun set(body: String, index: Int, done: Boolean)
}

/** One persisted string (SharedPreferences in the app, memory in tests). */
interface StringStore {
    fun read(): String?
    fun write(value: String)
}

/**
 * `{sha256(body): {"a": useCounter, "d": {"index": done}}}`, at most [ChecklistTicks.MAX_BLOCKS] blocks (LRU).
 * Recency is a monotonic counter (one more than the largest stored one), never wall-clock, so clock changes
 * cannot reorder eviction. Reading the most recently used block does not rewrite the store.
 */
class JsonChecklistTickStore(private val backing: StringStore) : ChecklistTickStore {

    private fun load(): JSONObject = backing.read()?.let { runCatching { JSONObject(it) }.getOrNull() } ?: JSONObject()

    private fun JSONObject.use(key: String): Long = optJSONObject(key)?.optLong("a") ?: 0L

    private fun JSONObject.latest(): Long = keys().asSequence().maxOfOrNull { use(it) } ?: 0L

    @Synchronized
    override fun overrides(body: String): Map<Int, Boolean> {
        val all = load()
        val key = ChecklistTicks.blockKey(body)
        val entry = all.optJSONObject(key) ?: return emptyMap()
        val latest = all.latest()
        if (entry.optLong("a") != latest) { // reading counts as use
            entry.put("a", latest + 1)
            backing.write(all.toString())
        }
        val d = entry.optJSONObject("d") ?: return emptyMap()
        return d.keys().asSequence().mapNotNull { k -> k.toIntOrNull()?.let { it to d.optBoolean(k) } }.toMap()
    }

    @Synchronized
    override fun set(body: String, index: Int, done: Boolean) {
        val all = load()
        val key = ChecklistTicks.blockKey(body)
        val entry = all.optJSONObject(key) ?: JSONObject()
        val d = entry.optJSONObject("d") ?: JSONObject()
        val latest = all.latest()
        val unchanged = all.has(key) && d.has(index.toString()) && d.optBoolean(index.toString()) == done && entry.optLong("a") == latest
        if (unchanged) return
        d.put(index.toString(), done)
        entry.put("d", d).put("a", if (all.has(key) && entry.optLong("a") == latest) latest else latest + 1)
        all.put(key, entry)
        val extra = all.length() - ChecklistTicks.MAX_BLOCKS
        if (extra > 0) {
            all.keys().asSequence().toList()
                .filter { it != key }
                .sortedBy { all.use(it) }
                .take(extra)
                .forEach { all.remove(it) }
        }
        backing.write(all.toString())
    }
}

object ChecklistTicks {
    const val MAX_BLOCKS = 500
    private const val PREFS = "senko_checklist_ticks"
    private const val KEY = "ticks_v1"

    @Volatile private var instance: ChecklistTickStore? = null

    /** Lower-case hex SHA-256 of the block body's UTF-8 bytes. */
    fun blockKey(body: String): String =
        MessageDigest.getInstance("SHA-256").digest(body.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it.toInt() and 0xFF) }

    /** App-wide store backed by private SharedPreferences. */
    fun get(context: Context): ChecklistTickStore = instance ?: synchronized(this) {
        instance ?: run {
            val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            JsonChecklistTickStore(object : StringStore {
                override fun read(): String? = prefs.getString(KEY, null)
                override fun write(value: String) { prefs.edit().putString(KEY, value).apply() }
            })
        }.also { instance = it }
    }
}
