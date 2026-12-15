package com.usesenko.app.publish

import android.content.Context
import com.usesenko.app.managed.SenkoApiClient
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject

/**
 * The owner's published apps for Home's "On the web" section. Home never waits and never shows a
 * failure: it draws the last list the backend gave, kept on the device, and that list is replaced
 * whenever a newer one arrives.
 *
 * Only apps that have an address are kept; one without has nothing to open.
 */
internal class PublishedAppsHomeStore(
    private val saved: Saved,
    private val list: suspend () -> PublishList,
    /** Milliseconds that only ever go forward. */
    private val clock: () -> Long = { System.nanoTime() / 1_000_000 },
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
) {
    /** Where the last list is kept between launches. Null means none. */
    interface Saved {
        fun read(): String?
        fun write(value: String?)
    }

    private val current = MutableStateFlow(decode(saved.read()))
    /** Newest first, as the backend lists them. */
    val apps: StateFlow<List<PublishedAppsModel.App>> = current

    private val turn = Mutex()
    private var asked: Long? = null
    /** Goes up when the account changes, so an answer that was asked for before is not used. */
    @Volatile private var account = 0
    private val owner = Any()

    /**
     * The session ended or another account took its place. The rows belong to the account that
     * was there: they leave Home and the device at once, and the next visit asks afresh.
     */
    fun accountChanged() = synchronized(owner) {
        account++
        asked = null
        runCatching { saved.write(null) }
        current.value = emptyList()
    }

    /** Home came on screen. Asks the backend unless it was asked within the last minute. */
    suspend fun homeVisible() = refresh(force = false)

    /** This device published, updated, paused, resumed or deleted an app: ask now, whatever the clock says. */
    fun appsChanged() { scope.launch { refresh(force = true) } }

    private suspend fun refresh(force: Boolean) = turn.withLock {
        val now = clock()
        if (!force && asked?.let { now - it < MINIMUM_GAP_MS } == true) return@withLock
        val before = asked
        val asker = account
        asked = now
        val account = try {
            list()
        } catch (e: CancellationException) {
            // Home went away before the answer came. That was not a try: coming back asks again.
            if (asked == now) asked = before
            throw e
        } catch (_: Exception) {
            // Offline, signed out, publishing switched off: what was there stays.
            return@withLock
        }
        val kept = JSONArray()
        for (app in account.apps) {
            if (PublishFlow.url(app) == null) continue
            kept.put(JSONObject().apply { for (field in FIELDS) put(field, app.opt(field) ?: JSONObject.NULL) })
        }
        val text = if (kept.length() == 0) null else kept.toString()
        // Checked and written in one step with `accountChanged`, which runs on another thread:
        // an answer for the account that just left must not be saved after its rows were removed.
        synchronized(owner) {
            if (asker != this.account) return@withLock
            runCatching { saved.write(text) }
            current.value = decode(text)
        }
    }

    companion object {
        const val MINIMUM_GAP_MS = 60_000L
        private const val PREFERENCES = "published_apps_home"
        /** Everything Home needs to draw a row, and nothing else from the backend's reply. */
        private val FIELDS = listOf("id", "name", "url", "status", "paused_reason")

        private fun decode(text: String?): List<PublishedAppsModel.App> = runCatching {
            val array = JSONArray(text ?: return emptyList())
            (0 until array.length()).mapNotNull { array.optJSONObject(it) }
                .map(PublishedAppsModel::app).filter { it.url != null }
        }.getOrDefault(emptyList())

        @Volatile private var shared: PublishedAppsHomeStore? = null

        /** Called by the session's owner when it signs out or its session is thrown away. */
        fun sessionEnded(context: Context) = synchronized(this) {
            // Under the same lock as `get`, so a store made at this moment cannot read rows that
            // are about to be removed. Without a store yet, the saved rows are still on the device.
            shared?.accountChanged() ?: context.applicationContext
                .getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE).edit().remove("apps").commit()
            Unit
        }

        /** One store for the app: Home, the publish screens and the agent's command all meet in it. */
        fun get(context: Context): PublishedAppsHomeStore = shared ?: synchronized(this) {
            shared ?: run {
                val app = context.applicationContext
                val preferences = app.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
                val backend = PublishBackend.live(SenkoApiClient.get(app))
                PublishedAppsHomeStore(
                    object : Saved {
                        override fun read(): String? = preferences.getString("apps", null)
                        override fun write(value: String?) {
                            preferences.edit().apply { if (value == null) remove("apps") else putString("apps", value) }.apply()
                        }
                    },
                    backend::list,
                ).also { shared = it }
            }
        }
    }
}
