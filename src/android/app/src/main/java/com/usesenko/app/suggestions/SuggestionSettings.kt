package com.usesenko.app.suggestions

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray

/**
 * The person's choices for suggestions, plus what the scheduler remembers between runs.
 * Off until the person turns it on. Shares the `suggestions` preferences file with [TaskUseLog].
 */
class SuggestionSettings(private val prefs: SharedPreferences) {
    constructor(context: Context) : this(context.getSharedPreferences(FILE, Context.MODE_PRIVATE))

    var enabled: Boolean
        get() = prefs.getBoolean(ENABLED_KEY, false)
        set(value) {
            val editor = prefs.edit().putBoolean(ENABLED_KEY, value)
            if (value && !prefs.contains(TRY_THIS_ANCHOR_KEY)) {
                editor.putLong(TRY_THIS_ANCHOR_KEY, System.currentTimeMillis())
            }
            editor.apply()
        }

    /** Stable epoch ms used to schedule the first "try this" idea so opening the app never pushes it out forever. */
    var tryThisAnchor: Long?
        get() = if (prefs.contains(TRY_THIS_ANCHOR_KEY)) prefs.getLong(TRY_THIS_ANCHOR_KEY, 0L) else null
        set(value) {
            val editor = prefs.edit()
            if (value != null) editor.putLong(TRY_THIS_ANCHOR_KEY, value) else editor.remove(TRY_THIS_ANCHOR_KEY)
            editor.apply()
        }

    /** Returns the stored anchor or persists [now] once so later replans keep the same baseline. */
    fun ensureTryThisAnchor(now: Long = System.currentTimeMillis()): Long {
        val existing = tryThisAnchor
        if (existing != null) return existing
        tryThisAnchor = now
        return now
    }

    /** Clears any miss streak and 30-day pause when the person explicitly turns suggestions (or one kind) back on. */
    fun clearPause(kind: SuggestionKind? = null) {
        val current = history
        val keys = if (kind != null) setOf(kind.raw) else SuggestionKind.entries.map { it.raw }.toSet()
        val nextMisses = current.misses.filterKeys { it !in keys }
        val nextPaused = current.pausedUntil.filterKeys { it !in keys }
        if (nextMisses.size != current.misses.size || nextPaused.size != current.pausedUntil.size) {
            history = current.copy(misses = nextMisses, pausedUntil = nextPaused)
        }
    }

    /** Earliest planned suggestion still ahead of [now]. */
    fun nextPlanned(now: Long = System.currentTimeMillis()): PlannedSuggestion? =
        planned.filter { it.fireAt > now }.minByOrNull { it.fireAt }

    /** Each type is on once suggestions are, until the person turns it off. */
    fun isOn(kind: SuggestionKind): Boolean = !prefs.getBoolean(kindKey(kind), false)

    fun set(kind: SuggestionKind, on: Boolean) {
        prefs.edit().putBoolean(kindKey(kind), !on).apply()
    }

    /** Empty when the master switch is off. */
    val enabledKinds: Set<SuggestionKind>
        get() = if (!enabled) emptySet() else SuggestionKind.entries.filter(::isOn).toSet()

    var history: SuggestionHistory
        get() = runCatching { prefs.getString(HISTORY_KEY, null)?.let { SuggestionHistory.fromJson(org.json.JSONObject(it)) } }
            .getOrNull() ?: SuggestionHistory()
        set(value) { prefs.edit().putString(HISTORY_KEY, value.toJson().toString()).apply() }

    /** What was last handed to AlarmManager, so a later run can cancel it and tell which ones fired. */
    var planned: List<PlannedSuggestion>
        get() = runCatching {
            val rows = JSONArray(prefs.getString(PLANNED_KEY, null) ?: return@runCatching emptyList())
            (0 until rows.length()).mapNotNull { rows.optJSONObject(it)?.let { row -> PlannedSuggestion.fromJson(row) } }
        }.getOrDefault(emptyList())
        set(value) { prefs.edit().putString(PLANNED_KEY, JSONArray(value.map { it.toJson() }).toString()).apply() }

    companion object {
        const val FILE = "suggestions"
        private const val ENABLED_KEY = "enabled"
        private const val HISTORY_KEY = "history_v1"
        private const val PLANNED_KEY = "planned_v1"
        private const val TRY_THIS_ANCHOR_KEY = "try_this_anchor_v1"
        private fun kindKey(kind: SuggestionKind) = "kind_off_${kind.raw}"

        /** Serializes read-modify-write of history and planned between the app and the alarm receiver. */
        val lock = Any()
    }
}
