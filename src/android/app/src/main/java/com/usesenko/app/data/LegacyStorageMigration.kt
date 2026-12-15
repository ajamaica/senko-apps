package com.usesenko.app.data

import android.content.Context
import android.util.Log
import java.io.File

/**
 * One-time move of storage that still carried the pre-Senko "minis" names.
 *
 * Runs from `SenkoApp.attachBaseContext`, before any ContentProvider, Room
 * database or SharedPreferences is opened, so every later reader only ever
 * sees the new names. Each step is a rename that is skipped when the new
 * name already exists (the new copy wins, the old one is left alone) and
 * every failure is logged and swallowed: a migration problem must never stop
 * the app from starting.
 */
object LegacyStorageMigration {
    private const val TAG = "LegacyStorageMigration"
    private const val LEGACY = "minis"

    /** filesDir directories: old name → new name. */
    internal val DIRECTORIES = listOf(
        "$LEGACY-sessions" to "senko-sessions",
        "$LEGACY-global" to "senko-global",
        "$LEGACY-config" to "senko-config",
    )

    /** Tab-pool session of the agent's browser (was `minis-browser-use`). */
    const val BROWSER_SESSION = "senko-browser-use"

    /** SQLite files (each with its -wal/-shm/-journal companions). */
    internal const val CHAT_DB = "senko.db"
    internal const val CONFIG_AUDIT_DB = "senko-config-audit.db"
    private val SQLITE_SUFFIXES = listOf("", "-wal", "-shm", "-journal")

    /** SharedPreferences files: every `minis_<x>` became `senko_<x>`. */
    internal val PREFERENCES = listOf(
        "alarms_prefs", "auto_compact_prefs", "config_permission", "device_identity",
        "enhanced_cache_prefs", "fast_mode_prefs", "memory_prefs", "scheduled_notifications",
        "scheduled_tasks_prefs", "settings", "wait_prefs",
    ).map { "${LEGACY}_$it" to "senko_$it" }

    /** Keys renamed inside a preferences file: (file, old key, new key). */
    private val PREFERENCE_KEYS = listOf(
        Triple("senko_config_permission", "${LEGACY}_config_enabled", "senko_config_enabled"),
    )

    fun run(context: Context) {
        val files = context.filesDir
        DIRECTORIES.forEach { (old, new) -> move(File(files, old), File(files, new)) }
        // The agent browser's tab pool is keyed by a fixed session name.
        move(File(files, "browser_tabs/$LEGACY-browser-use.json"), File(files, "browser_tabs/$BROWSER_SESSION.json"))
        move(File(files, "senko-sessions/$LEGACY-browser-use"), File(files, "senko-sessions/$BROWSER_SESSION"))
        moveSqlite(context.getDatabasePath("$LEGACY.db"), context.getDatabasePath(CHAT_DB))
        moveSqlite(File(files, "$LEGACY-config-audit.db"), File(files, CONFIG_AUDIT_DB))
        // Daily logs: minis-YYYY-MM-DD.log → senko-YYYY-MM-DD.log.
        File(files, "logs").listFiles { f -> f.name.startsWith("$LEGACY-") && f.name.endsWith(".log") }
            ?.forEach { move(it, File(it.parentFile, "senko-" + it.name.removePrefix("$LEGACY-"))) }
        val prefsDir = File(context.applicationInfo.dataDir, "shared_prefs")
        PREFERENCES.forEach { (old, new) -> move(File(prefsDir, "$old.xml"), File(prefsDir, "$new.xml")) }
        PREFERENCE_KEYS.forEach { (file, old, new) ->
            runCatching {
                val prefs = context.getSharedPreferences(file, Context.MODE_PRIVATE)
                if (prefs.contains(old)) {
                    val editor = prefs.edit()
                    if (!prefs.contains(new)) prefs.all[old]?.let { putAny(editor, new, it) }
                    editor.remove(old).commit()
                }
            }.onFailure { Log.w(TAG, "key $file/$old: ${it.message}") }
        }
    }

    /**
     * Host paths saved before the rename (chat links, older markdown) still
     * name the old directories; point them at the new ones.
     */
    fun normalizeHostPath(path: String): String {
        for ((old, new) in DIRECTORIES) {
            val marker = "/files/$old"
            val at = path.indexOf(marker)
            if (at >= 0 && (path.length == at + marker.length || path[at + marker.length] == '/')) {
                return path.substring(0, at) + "/files/$new" + path.substring(at + marker.length)
            }
        }
        return path
    }

    internal fun moveSqlite(old: File, new: File) {
        // A live new database wins outright; never mix companions of two databases.
        if (new.exists() || !old.exists()) return
        SQLITE_SUFFIXES.forEach { suffix ->
            move(File(old.path + suffix), File(new.path + suffix))
        }
    }

    internal fun move(old: File, new: File) {
        if (!old.exists() || new.exists()) return
        runCatching {
            new.parentFile?.mkdirs()
            if (!old.renameTo(new)) Log.w(TAG, "could not rename ${old.name} to ${new.name}")
        }.onFailure { Log.w(TAG, "rename ${old.name}: ${it.message}") }
    }

    private fun putAny(editor: android.content.SharedPreferences.Editor, key: String, value: Any) {
        when (value) {
            is Boolean -> editor.putBoolean(key, value)
            is Int -> editor.putInt(key, value)
            is Long -> editor.putLong(key, value)
            is Float -> editor.putFloat(key, value)
            is String -> editor.putString(key, value)
            is Set<*> -> editor.putStringSet(key, value.filterIsInstance<String>().toSet())
        }
    }
}
