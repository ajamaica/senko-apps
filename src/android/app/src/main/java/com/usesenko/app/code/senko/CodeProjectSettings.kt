package com.usesenko.app.code.senko

import android.content.Context
import android.util.Log
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeStore
import java.io.File
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json

/**
 * A project's Senko settings, kept in app data beside Phase 2's `state.json` (`filesDir/code/<id>/senko.json`), never in
 * the project folder and never with chat history. iOS twin: Code/Senko/CodeProjectSettings.swift.
 */
@Serializable
data class CodeProjectSettings(
    /** Build machines the person allowed for this project (asked once per project; Phase 4 uses them). */
    val trustedBuildMachines: Set<String> = emptySet(),
    /** Who the project's commits are by (set from the GitHub account when the project is cloned from GitHub). */
    val commitIdentity: CodeCommitIdentity? = null,
    /**
     * The remotes Senko uses, by name: the URL a clone came from, or one the person confirmed. Fetch, pull and push take
     * their URL from here, never from the repository's own configuration (which the project can change).
     */
    val remotes: Map<String, String> = emptyMap(),
    /** The project's saved run commands (the Run tab). */
    val runCommands: List<CodeRunCommand> = emptyList(),
    /**
     * Which build machine runs each language's server (Phase 5), by the engine's language id: the machine's id. Choosing
     * one starts nothing; only the person's tap on a start card does. Read tolerantly (a damaged value reads as none, the
     * rest of the settings stay). Schema 3 once any is set.
     */
    @Serializable(with = CodeTolerantStringMap::class)
    val serverHosts: Map<String, String> = emptyMap(),
    val schema: Int = 2,
)

/** A `{name: string}` object read tolerantly: anything else (another type, a non-string value) reads as empty or is left out. */
object CodeTolerantStringMap : kotlinx.serialization.KSerializer<Map<String, String>> {
    private val delegate = MapSerializer(String.serializer(), String.serializer())
    override val descriptor = delegate.descriptor

    override fun serialize(encoder: kotlinx.serialization.encoding.Encoder, value: Map<String, String>) =
        delegate.serialize(encoder, value.toSortedMap())

    override fun deserialize(decoder: kotlinx.serialization.encoding.Decoder): Map<String, String> {
        val json = decoder as? kotlinx.serialization.json.JsonDecoder ?: return runCatching { delegate.deserialize(decoder) }.getOrDefault(emptyMap())
        val element = json.decodeJsonElement() as? kotlinx.serialization.json.JsonObject ?: return emptyMap()
        return element.mapNotNull { (key, value) ->
            (value as? kotlinx.serialization.json.JsonPrimitive)?.takeIf { it.isString }?.let { key to it.content }
        }.toMap()
    }
}

/** The name and address a project's commits are made with. */
@Serializable
data class CodeCommitIdentity(val name: String, val email: String)

/**
 * A run command the person saved: what the Run tab shows ([label]), the command line, and where it runs (a build machine's
 * id; null for this device). [id] (Task 9c, iOS's shape): an uppercase UUID; a file written before ids existed has none,
 * and [key] then derives one from the other fields, the same on every read. The Run tab's rules are in
 * code/run/CodeRunCommand.kt.
 */
@Serializable
data class CodeRunCommand(val label: String, val command: String, val machine: String? = null, val id: String? = null) {
    /** The command's stable id: [id] when it is a UUID, else derived from the fields (SHA-256's first 16 bytes, as iOS). */
    val key: java.util.UUID
        get() = id?.let { runCatching { java.util.UUID.fromString(it) }.getOrNull() } ?: derivedId(label, command, machine)

    override fun toString(): String = "CodeRunCommand($key)"

    companion object {
        fun derivedId(label: String, command: String, machine: String?): java.util.UUID {
            val digest = java.security.MessageDigest.getInstance("SHA-256")
                .digest((label + "\u0000" + command + "\u0000" + (machine ?: "")).toByteArray(Charsets.UTF_8))
            val buffer = java.nio.ByteBuffer.wrap(digest, 0, 16)
            return java.util.UUID(buffer.long, buffer.long)
        }
    }
}

/**
 * Reads and writes `senko.json` under [root] (Code's app data). Read from disk each time, so a project Phase 2 forgot
 * (its whole `<id>/` folder deleted, CodeStore.forget) never comes back with old settings. Plain JVM code.
 */
class CodeProjectSettingsStore(private val root: File) {
    fun settings(id: CodeProjectId): CodeProjectSettings = runCatching {
        JSON.decodeFromString(CodeProjectSettings.serializer(), file(id).readText())
    }.getOrDefault(CodeProjectSettings())

    /**
     * Changes the project's settings and writes them at once (atomically). Serialized per file for the whole process (the
     * Git tab, the Run tab and the coordinator each make their own store), each write through its own temporary file,
     * synced before it replaces `senko.json`. A write that fails keeps the old file and answers false.
     */
    fun update(id: CodeProjectId, change: (CodeProjectSettings) -> CodeProjectSettings): Boolean {
        val target = file(id)
        return synchronized(lockFor(target)) {
            val changed = change(settings(id))
            val next = changed.copy(schema = maxOf(changed.schema, if (changed.serverHosts.isEmpty()) 2 else 3))
            var temp: File? = null
            runCatching {
                target.parentFile?.mkdirs()
                temp = File(target.parentFile, ".${target.name}.${java.util.UUID.randomUUID()}.tmp")
                java.io.FileOutputStream(temp!!).use { out ->
                    out.write(JSON.encodeToString(CodeProjectSettings.serializer(), next.copy(trustedBuildMachines = next.trustedBuildMachines.toSortedSet()))
                        .toByteArray(Charsets.UTF_8))
                    out.fd.sync()
                }
                if (!temp!!.renameTo(target)) error("rename failed")
            }.onFailure { Log.w(TAG, "settings write failed: ${it.javaClass.simpleName}") }
                .also { temp?.takeIf { it.exists() }?.delete() }.isSuccess
        }
    }

    /** The project was forgotten. CodeStore.forget already deleted its folder; this removes the file if it is still there. */
    fun forget(id: CodeProjectId) {
        file(id).delete()
    }

    private fun file(id: CodeProjectId) = File(File(root, id.raw), "senko.json")

    companion object {
        private const val TAG = "CodeSenko"
        /** One lock per settings file for the whole process. */
        private val locks = java.util.concurrent.ConcurrentHashMap<String, Any>()

        private fun lockFor(file: File): Any = locks.getOrPut(file.absoluteFile.normalize().path) { Any() }
        private val JSON = Json { ignoreUnknownKeys = true; encodeDefaults = true; coerceInputValues = true }

        /** The app's, in Code's app data. */
        fun application(context: Context) = CodeProjectSettingsStore(CodeStore.application(context).appData)
    }
}
