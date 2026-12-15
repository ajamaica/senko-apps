package com.usesenko.app.browser

import android.content.Context
import android.util.Log
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.URI
import java.util.Calendar
import java.util.UUID

/**
 * Persistent visit history with seven-day retention and consecutive-visit suppression. [getInstance] keeps the user's
 * history in the app's files; tests pass a [file] of their own.
 */
class BrowserHistoryStore internal constructor(private val file: File) {
    companion object {
        @Volatile private var instance: BrowserHistoryStore? = null
        fun getInstance(context: Context): BrowserHistoryStore = instance ?: synchronized(this) {
            instance ?: BrowserHistoryStore(File(context.applicationContext.filesDir, "browser_history.json")).also { instance = it }
        }
    }
    data class Entry(
        val id: String = UUID.randomUUID().toString(),
        val url: String,
        val title: String,
        val timestamp: Long = System.currentTimeMillis(),
        val domain: String = domainOf(url),
    )

    private val visits = ArrayList<Entry>()
    private val entriesState = MutableStateFlow<List<Entry>>(emptyList())
    /** The entries, newest first, as [getEntries]; updated on [record] and [clear]. */
    val entriesFlow: StateFlow<List<Entry>> = entriesState.asStateFlow()

    init {
        if (file.exists()) {
            try {
                val rows = JSONArray(file.readText())
                for (index in 0 until rows.length()) {
                    val row = rows.getJSONObject(index)
                    visits.add(Entry(
                        id = row.optString("id", UUID.randomUUID().toString()),
                        url = row.optString("url"), title = row.optString("title"),
                        timestamp = row.optLong("timestamp"), domain = row.optString("domain"),
                    ))
                }
                removeExpired()
            } catch (error: Exception) {
                // Keep any valid prefix already loaded, as with an interrupted history file.
                Log.w("BrowserHistory", "Could not load browser history", error)
            }
        }
        publish()
    }

    @Synchronized
    fun record(url: String, title: String) {
        if (url.isEmpty() || visits.lastOrNull()?.url == url) return
        visits.add(Entry(url = url, title = title))
        removeExpired()
        persist()
        publish()
    }

    @Synchronized
    fun getEntries(): List<Entry> = visits.sortedByDescending { it.timestamp }

    /**
     * Entries (newest first) whose title or address holds every word of [query], ignoring case, from the last [days] days
     * when given (iOS twin: BrowserHistoryStore.search(_:days:now:)).
     */
    fun search(query: String, days: Int?, now: Long = System.currentTimeMillis()): List<Entry> {
        val words = query.lowercase().split(Regex("\\s+")).filter { it.isNotEmpty() }
        val cutoff = days?.let { now - it.coerceAtLeast(0) * 86_400_000L }
        return getEntries().filter { entry ->
            if (cutoff != null && entry.timestamp < cutoff) return@filter false
            val haystack = (entry.title + " " + entry.url).lowercase()
            words.all { haystack.contains(it) }
        }
    }

    fun search(query: String): List<Entry> {
        val needle = query.trim()
        return getEntries().filter { it.url.contains(needle, ignoreCase = true) || it.title.contains(needle, ignoreCase = true) }
    }

    fun groupedByDay(): Map<String, List<Entry>> {
        val today = Calendar.getInstance()
        val yesterday = (today.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, -1) }
        fun sameDay(a: Calendar, b: Calendar) = a.get(Calendar.YEAR) == b.get(Calendar.YEAR) && a.get(Calendar.DAY_OF_YEAR) == b.get(Calendar.DAY_OF_YEAR)
        return getEntries().groupBy { visit ->
            val day = Calendar.getInstance().apply { timeInMillis = visit.timestamp }
            when {
                sameDay(day, today) -> "Today"
                sameDay(day, yesterday) -> "Yesterday"
                else -> "${day.get(Calendar.MONTH) + 1}/${day.get(Calendar.DAY_OF_MONTH)}"
            }
        }
    }

    fun uniqueDomains(): List<String> = getEntries().map { it.domain }.filter { it.isNotEmpty() }.distinct().sorted()

    @Synchronized
    fun clear() {
        visits.clear()
        persist()
        publish()
    }

    private fun publish() {
        entriesState.value = visits.sortedByDescending { it.timestamp }
    }

    private fun removeExpired() {
        val cutoff = System.currentTimeMillis() - 7L * 24 * 60 * 60 * 1000
        visits.removeAll { it.timestamp < cutoff }
    }

    private fun persist() {
        try {
            val rows = JSONArray(visits.map { visit ->
                JSONObject().put("id", visit.id).put("url", visit.url).put("title", visit.title)
                    .put("timestamp", visit.timestamp).put("domain", visit.domain)
            })
            file.writeText(rows.toString())
        } catch (error: Exception) {
            Log.w("BrowserHistory", "Could not save browser history", error)
        }
    }
}

private fun domainOf(url: String): String = try { URI(url).host.orEmpty() } catch (_: Exception) { "" }
