package com.usesenko.app.browser

import android.content.Context
import android.util.Log
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

data class BrowserBookmark(
    val id: String = UUID.randomUUID().toString(),
    val url: String,
    val title: String,
    val createdAt: Long = System.currentTimeMillis(),
)

/** Pure list operations, kept apart from file I/O so they can be unit tested. */
object BrowserBookmarks {
    /** Newest first; re-adding an existing URL moves it to the top with the new title. */
    fun add(list: List<BrowserBookmark>, url: String, title: String, now: Long = System.currentTimeMillis()): List<BrowserBookmark> {
        if (url.isBlank()) return list
        val existing = list.firstOrNull { it.url == url }
        val bookmark = (existing ?: BrowserBookmark(url = url, title = title, createdAt = now))
            .copy(title = title.ifBlank { existing?.title ?: url }, createdAt = now)
        return listOf(bookmark) + list.filterNot { it.url == url }
    }

    fun remove(list: List<BrowserBookmark>, url: String): List<BrowserBookmark> = list.filterNot { it.url == url }

    fun contains(list: List<BrowserBookmark>, url: String): Boolean = url.isNotBlank() && list.any { it.url == url }

    fun toJson(list: List<BrowserBookmark>): String = JSONArray().apply {
        list.forEach { put(JSONObject().put("id", it.id).put("url", it.url).put("title", it.title).put("createdAt", it.createdAt)) }
    }.toString()

    fun fromJson(json: String): List<BrowserBookmark> = runCatching {
        val array = JSONArray(json)
        (0 until array.length()).mapNotNull { index ->
            val obj = array.getJSONObject(index)
            val url = obj.optString("url")
            if (url.isBlank()) null else BrowserBookmark(
                id = obj.optString("id").ifBlank { UUID.randomUUID().toString() },
                url = url,
                title = obj.optString("title"),
                createdAt = obj.optLong("createdAt"),
            )
        }
    }.getOrDefault(emptyList())
}

/** User bookmarks for the in-app browser, persisted like [BrowserHistoryStore]. Tests pass a [file] of their own. */
class BrowserBookmarkStore internal constructor(private val file: File) {
    companion object {
        private const val TAG = "BrowserBookmarks"
        private const val FILENAME = "browser_bookmarks.json"

        @Volatile
        private var instance: BrowserBookmarkStore? = null

        fun getInstance(context: Context): BrowserBookmarkStore =
            instance ?: synchronized(this) {
                instance ?: BrowserBookmarkStore(File(context.applicationContext.filesDir, FILENAME)).also { instance = it }
            }
    }

    private val _bookmarks = MutableStateFlow(load())
    val bookmarks: StateFlow<List<BrowserBookmark>> = _bookmarks.asStateFlow()

    fun add(url: String, title: String) = update(BrowserBookmarks.add(_bookmarks.value, url, title))

    fun remove(url: String) = update(BrowserBookmarks.remove(_bookmarks.value, url))

    fun contains(url: String): Boolean = BrowserBookmarks.contains(_bookmarks.value, url)

    private fun update(list: List<BrowserBookmark>) {
        _bookmarks.value = list
        try {
            file.writeText(BrowserBookmarks.toJson(list))
        } catch (e: Exception) {
            Log.w(TAG, "Failed to save bookmarks: ${e.message}")
        }
    }

    private fun load(): List<BrowserBookmark> = try {
        if (file.exists()) BrowserBookmarks.fromJson(file.readText()) else emptyList()
    } catch (e: Exception) {
        Log.w(TAG, "Failed to load bookmarks: ${e.message}")
        emptyList()
    }
}
