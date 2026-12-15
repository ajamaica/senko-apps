package com.usesenko.app.data.repository

import android.content.Context
import android.util.Log
import com.usesenko.app.util.EncryptedPrefsFactory
import java.io.File
import java.util.UUID
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONArray
import org.json.JSONObject

/** Metadata and encrypted values are persisted separately. */
class EnvVarRepository(private val context: Context) {
    companion object {
        private val validName = Regex("[A-Za-z][A-Za-z0-9_]*")

        /** A restored name is plain ASCII: a letter or `_`, then letters, digits and `_`. */
        private val restorableName = Regex("[A-Za-z_][A-Za-z0-9_]*")

        /** Words that say the value is a secret; one must come after a name's first word. */
        private val secretWords = setOf("KEY", "TOKEN", "SECRET", "PASSWORD", "PAT")

        /** The last word of a name that holds a credential: Android's own list, kept with [secretWords]. */
        private val dataEndings = setOf("API_KEY", "KEY", "TOKEN", "SECRET", "PASSWORD", "ID", "USER", "USERNAME", "EMAIL", "REGION", "PROJECT", "ORG")

        /** Last words that say the value is where something goes or what runs, whatever came before (iOS's list). */
        private val routingEndings = setOf(
            "URL", "URI", "PATH", "FILE", "DIR", "CMD", "COMMAND", "HELPER", "PROVIDER", "HOST", "ENDPOINT", "ADDR", "ADDRESS",
            "SERVER", "PROXY", "PROGRAM", "EXEC", "SOCK", "SOCKET",
        )

        /**
         * Words that, anywhere in a name, say the value is where something goes, what runs, or what is read:
         * an address, a path, options, a command, configuration, a proxy. A name with one is never restored.
         */
        private val routingWords = setOf(
            "URL", "URI", "BASE", "HOST", "ENDPOINT", "PROXY", "PATH", "HOME", "DIR", "OPTIONS", "OPTS", "COMMAND", "CMD",
            "CONFIG", "PRELOAD", "LIBRARY", "AUDIT", "STARTUP", "EXEC", "SOCK", "SOCKET", "REGISTRY", "INDEX", "MIRROR",
        )

        /** First words of the tools whose variables change how they run (git, npm, pip, the interpreters, the loader). */
        private val toolPrefixes = setOf("LD", "GIT", "NPM", "PIP", "PYTHON", "NODE", "PERL", "PERL5LIB", "RUBY", "BASH", "ZSH", "XDG", "LESS", "MAN", "SENKO", "TYPESAFE")

        /**
         * Whether a variable of this name may come back from a backup without the user seeing it. Both rules must
         * pass. iOS's: a plain ASCII name with a secret word ([secretWords]) after its first word, a last word that is
         * not one of [routingEndings], and not `GIT_CONFIG_…`. Android's own, which refuses more: the last word (or
         * two) is a credential's ([dataEndings]), no word routes, runs or configures ([routingWords]) and the first
         * is not a tool's ([toolPrefixes]). So a region, an account or a user name stays out too, as on iOS. The
         * app's own names are refused separately (`GuestEnvironment.isManagedName`), and a restore never replaces
         * a variable the device has. The editor still lets the user set any name on purpose.
         */
        fun restorableFromBackup(name: String): Boolean {
            val trimmed = name.trim()
            if (!restorableName.matches(trimmed)) return false
            val words = trimmed.uppercase().split('_')
            if (words.size < 2 || words.any { it.isEmpty() }) return false
            if (words.drop(1).none { it in secretWords } || words.last() in routingEndings) return false
            if (trimmed.uppercase().startsWith("GIT_CONFIG_")) return false
            if (words.first() in toolPrefixes || words.any { it in routingWords }) return false
            return words.last() in dataEndings || words.takeLast(2).joinToString("_") in dataEndings
        }

        /** A value as it is stored: printable ASCII and tabs only. */
        fun storedForm(value: String): String = value.filter { it in ' '..'~' || it == '\t' }
    }
    data class EnvVarEntry(
        val id: String = UUID.randomUUID().toString(),
        val key: String,
        val note: String = "",
        val createdAt: Long = System.currentTimeMillis(),
    )

    private val metadataFile = File(context.filesDir, "env-vars.json")
    private val values by lazy { EncryptedPrefsFactory.safeCreate(context, "env_var_values") }
    private val currentEntries = MutableStateFlow(readMetadata())
    private val currentRevision = MutableStateFlow(0L)
    val entries: StateFlow<List<EnvVarEntry>> = currentEntries.asStateFlow()
    val revision: StateFlow<Long> = currentRevision.asStateFlow()

    fun isValidKey(key: String): Boolean = validName.matches(key)

    fun isDuplicateKey(key: String, excludeId: String? = null): Boolean =
        entries.value.any { it.key.equals(key, ignoreCase = true) && it.id != excludeId }

    fun add(key: String, value: String, note: String = ""): Boolean {
        val name = key.trim().uppercase()
        if (!isValidKey(name) || isDuplicateKey(name)) return false
        if (!values.edit().putString(name, cleanValue(value)).commit()) return false
        publish(entries.value + EnvVarEntry(key = name, note = note.trim()))
        Log.i("EnvVarRepository", "Added env var: $name")
        return true
    }

    fun update(id: String, newKey: String, newValue: String, newNote: String = ""): Boolean {
        val name = newKey.trim().uppercase()
        val old = entries.value.firstOrNull { it.id == id } ?: return false
        if (!isValidKey(name) || isDuplicateKey(name, id)) return false
        val edit = values.edit().putString(name, cleanValue(newValue))
        if (name != old.key) edit.remove(old.key)
        if (!edit.commit()) return false
        publish(entries.value.map { if (it.id == id) it.copy(key = name, note = newNote.trim()) else it })
        Log.i("EnvVarRepository", "Updated env var: ${old.key} → $name")
        return true
    }

    fun delete(id: String) {
        val entry = entries.value.firstOrNull { it.id == id } ?: return
        if (!values.edit().remove(entry.key).commit()) return
        publish(entries.value.filterNot { it.id == id })
        Log.i("EnvVarRepository", "Deleted env var: ${entry.key}")
    }

    fun getValue(key: String): String? = values.getString(key, null)

    fun allAsDict(): Map<String, String> = buildMap {
        currentEntries.value.forEach { entry -> this@EnvVarRepository.getValue(entry.key)?.let { put(entry.key, it) } }
    }

    private fun cleanValue(value: String) = storedForm(value)

    private fun publish(updated: List<EnvVarEntry>) {
        currentEntries.value = updated
        try {
            val json = JSONArray(updated.map { entry ->
                JSONObject().put("id", entry.id).put("key", entry.key).apply {
                        if (entry.note.isNotEmpty()) put("note", entry.note)
                    }.put("createdAt", entry.createdAt)
            })
            metadataFile.writeText(json.toString())
        } catch (error: Exception) {
            // A metadata write failure does not undo a committed encrypted value.
            Log.e("EnvVarRepository", "Failed to save metadata: ${error.message}")
        }
        currentRevision.value += 1
    }

    private fun readMetadata(): List<EnvVarEntry> = try {
        if (!metadataFile.exists()) emptyList() else {
            val json = JSONArray(metadataFile.readText())
            List(json.length()) { index ->
                val row = json.getJSONObject(index)
                EnvVarEntry(
                    id = row.optString("id", UUID.randomUUID().toString()),
                    key = row.optString("key", ""),
                    note = row.optString("note", ""),
                    createdAt = row.optLong("createdAt", 0L),
                )
            }
        }
    } catch (error: Exception) {
        Log.e("EnvVarRepository", "Failed to load metadata: ${error.message}")
        emptyList()
    }
}
