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
        set(value) { prefs.edit().putBoolean(ENABLED_KEY, value).apply() }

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
        private fun kindKey(kind: SuggestionKind) = "kind_off_${kind.raw}"

        /** Serializes read-modify-write of history and planned between the app and the alarm receiver. */
        val lock = Any()
    }
}
