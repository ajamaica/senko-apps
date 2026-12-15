package com.usesenko.app.wait

import android.content.Context
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.chat.blocks.checklist.StringStore
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import org.json.JSONArray
import org.json.JSONObject

/** Persisted waits plus per-chat resume timestamps, one JSON document. */
class WaitStore(private val store: StringStore) {
    private data class Doc(val waits: MutableList<Wait>, val resumes: MutableMap<String, MutableList<Long>>)

    private val _waits = MutableStateFlow<List<Wait>>(emptyList())
    /** Live view of every persisted wait; updated on each write. */
    val waits: StateFlow<List<Wait>> = _waits

    init { _waits.value = all() }

    @Synchronized private fun load(): Doc {
        val raw = store.read() ?: return Doc(mutableListOf(), mutableMapOf())
        return runCatching {
            val o = JSONObject(raw)
            val arr = o.optJSONArray("waits") ?: JSONArray()
            val waits = (0 until arr.length()).mapNotNull { runCatching { Wait.fromJson(arr.getJSONObject(it)) }.getOrNull() }
            val r = o.optJSONObject("resumes") ?: JSONObject()
            val resumes = r.keys().asSequence().associateWith { k ->
                val a = r.getJSONArray(k); (0 until a.length()).map { a.getLong(it) }.toMutableList()
            }.toMutableMap()
            Doc(waits.toMutableList(), resumes)
        }.getOrElse { AppLogger.warning(TAG, "unreadable waits: ${it.message}"); Doc(mutableListOf(), mutableMapOf()) }
    }

    @Synchronized private fun save(doc: Doc) {
        val r = JSONObject()
        doc.resumes.forEach { (k, v) -> r.put(k, JSONArray(v)) }
        store.write(JSONObject().put("waits", JSONArray(doc.waits.map { it.toJson() })).put("resumes", r).toString())
        _waits.value = doc.waits.toList()
    }

    @Synchronized fun all(): List<Wait> = load().waits
    @Synchronized fun forSession(sessionId: String): List<Wait> = all().filter { it.sessionId == sessionId }
    @Synchronized fun get(id: String): Wait? = all().firstOrNull { it.id == id }

    @Synchronized fun put(wait: Wait) {
        val d = load(); d.waits.removeAll { it.id == wait.id }; d.waits += wait; save(d)
    }

    @Synchronized fun remove(ids: Collection<String>) {
        val d = load(); d.waits.removeAll { it.id in ids }; save(d)
    }

    @Synchronized fun removeSession(sessionId: String): List<Wait> {
        val d = load()
        val gone = d.waits.filter { it.sessionId == sessionId }
        d.waits.removeAll { it.sessionId == sessionId }; d.resumes.remove(sessionId); save(d)
        return gone
    }

    @Synchronized fun resumes(sessionId: String, now: Long): List<Long> =
        load().resumes[sessionId].orEmpty().filter { now - it < 86_400 }

    @Synchronized fun recordResume(sessionId: String, now: Long) {
        val d = load()
        d.resumes[sessionId] = (d.resumes[sessionId].orEmpty().filter { now - it < 86_400 } + now).toMutableList()
        save(d)
    }

    companion object {
        private const val TAG = "WaitStore"
        private const val PREFS = "senko_wait_prefs"
        private const val KEY = "waits_json"
        @Volatile private var instance: WaitStore? = null

        fun get(context: Context): WaitStore = instance ?: synchronized(this) {
            instance ?: run {
                val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                WaitStore(object : StringStore {
                    override fun read(): String? = prefs.getString(KEY, null)
                    override fun write(value: String) { prefs.edit().putString(KEY, value).commit() }
                })
            }.also { instance = it }
        }
    }
}
