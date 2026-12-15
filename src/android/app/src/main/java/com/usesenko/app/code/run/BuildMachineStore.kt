package com.usesenko.app.code.run

import android.content.Context
import com.usesenko.app.code.core.CodeStore
import java.io.File
import java.io.FileOutputStream
import java.util.UUID
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull

/**
 * The person's build machines, in Code's own app data: `<appData>/build-machines.json` (`filesDir/code` for the app), a
 * JSON array of `{"host","id","name","port","user","workFolder"}` (keys sorted, the id an uppercase UUID: iOS's shape) in
 * the order they were added, and the last connection test of each in `<appData>/build-machine-tests.json`
 * (`{"<id>":{"passed":bool,"at":<ms since 1970>}}`; Android's own encoding). Neither holds a secret (the device key is
 * Keystore-wrapped in no_backup, [CodeDeviceKey]), and neither is anywhere a Code shell can reach: the runtime's guest sees
 * only its image and the folders bound into it (`files/senko-global/{memory,skills,shared,mcp-servers}`, a chat's
 * `files/senko-sessions/<id>/…`, the person's mounted folders, and for a Code shell its project, private HOME and /tmp),
 * never `files/code`. Only the person adds, changes or deletes a machine: by their taps in Settings, or by their yes on
 * the sheet `senko-machines` shows for each one (MachinesOffloadHandler); nothing a model writes lands here unasked.
 * Entries that break the rules (a hand-edited or damaged file) are dropped on load, never connected to; loading
 * never rewrites the file. Tiny files, written atomically. iOS twin: Code/Run/BuildMachineStore.swift.
 */
class BuildMachineStore(val root: File, private val now: () -> Long = System::currentTimeMillis) {
    /** The last connection test of a machine. */
    data class TestRecord(val passed: Boolean, val at: Long)

    sealed class Failure : Exception() {
        class Invalid(val issues: List<BuildMachineIssue>) : Failure()
        class TooMany : Failure()
        class Storage : Failure()
    }

    private val lock = Any()
    private val _machines: MutableStateFlow<List<BuildMachine>>
    private val _lastTests: MutableStateFlow<Map<UUID, TestRecord>>
    val machines: StateFlow<List<BuildMachine>>
    val lastTests: StateFlow<Map<UUID, TestRecord>>

    init {
        val loaded = load(File(root, FILE_NAME))
        val ids = loaded.map { it.id }.toSet()
        _machines = MutableStateFlow(loaded)
        _lastTests = MutableStateFlow(loadTests(File(root, TESTS_FILE_NAME)).filterKeys { it in ids })
        machines = _machines.asStateFlow()
        lastTests = _lastTests.asStateFlow()
    }

    fun validate(machine: BuildMachine): List<BuildMachineIssue> = BuildMachineIssue.of(machine)

    fun machine(id: UUID): BuildMachine? = _machines.value.firstOrNull { it.id == id }

    /** Adds [machine], or replaces the one with its id in place. Refused with its issues when it breaks a rule; the file is written before the list changes. */
    fun save(machine: BuildMachine) = synchronized(lock) {
        val issues = validate(machine)
        if (issues.isNotEmpty()) throw Failure.Invalid(issues)
        val next = _machines.value.toMutableList()
        val index = next.indexOfFirst { it.id == machine.id }
        if (index >= 0) next[index] = machine
        else {
            if (next.size >= MAX_MACHINES) throw Failure.TooMany()
            next += machine
        }
        val before = if (index >= 0) _machines.value[index] else null
        write(next)
        _machines.value = next
        // Another host, port or account is another connection: the stored "Connected" was not about it.
        if (before != null && (before.host != machine.host || before.port != machine.port || before.user != machine.user) &&
            machine.id in _lastTests.value) {
            _lastTests.value = _lastTests.value - machine.id
            writeTests()
        }
    }

    /**
     * Removes the machine and its last result; false when there was no such machine or the file couldn't be written (then
     * nothing changed). Its pinned host key is the caller's ([BuildMachinesModel.delete]).
     */
    fun delete(id: UUID): Boolean = synchronized(lock) {
        val next = _machines.value.filter { it.id != id }
        if (next.size == _machines.value.size) return@synchronized false
        runCatching { write(next) }.getOrNull() ?: return@synchronized false
        _machines.value = next
        if (id in _lastTests.value) {
            _lastTests.value = _lastTests.value - id
            writeTests()
        }
        true
    }

    fun recordTest(id: UUID, passed: Boolean) = synchronized(lock) {
        if (machine(id) == null) return@synchronized
        _lastTests.value = _lastTests.value + (id to TestRecord(passed, now()))
        writeTests()
    }

    // Files

    private fun write(list: List<BuildMachine>) {
        val rows = JsonArray(list.map { m ->
            // Sorted keys, as iOS writes them.
            JsonObject(linkedMapOf(
                "host" to JsonPrimitive(m.host),
                "id" to JsonPrimitive(m.id.toString().uppercase()),
                "name" to JsonPrimitive(m.name),
                "port" to JsonPrimitive(m.port),
                "user" to JsonPrimitive(m.user),
                "workFolder" to JsonPrimitive(m.workFolder),
            ))
        })
        try {
            atomically(File(root, FILE_NAME), rows.toString())
        } catch (_: Exception) {
            throw Failure.Storage()
        }
    }

    private fun writeTests() {
        val rows = JsonObject(_lastTests.value.entries.sortedBy { it.key.toString() }.associate { (id, record) ->
            id.toString().uppercase() to JsonObject(linkedMapOf("at" to JsonPrimitive(record.at), "passed" to JsonPrimitive(record.passed)))
        })
        runCatching { atomically(File(root, TESTS_FILE_NAME), rows.toString()) }
    }

    private fun atomically(file: File, text: String) {
        if (!root.isDirectory && !root.mkdirs()) error("no folder")
        val temp = File(root, ".${file.name}.${UUID.randomUUID()}.tmp")
        try {
            FileOutputStream(temp).use { out ->
                out.write(text.toByteArray(Charsets.UTF_8))
                out.fd.sync()
            }
            if (!temp.renameTo(file)) error("rename failed")
        } finally {
            if (temp.exists()) temp.delete()
        }
    }

    companion object {
        const val FILE_NAME = "build-machines.json"
        const val TESTS_FILE_NAME = "build-machine-tests.json"
        /** More than anyone keeps; a file with more is cut there. */
        const val MAX_MACHINES = 64
        /** A larger file isn't one this app wrote: nothing loads. */
        private const val MAX_FILE_BYTES = 1L shl 20

        @Volatile private var shared: BuildMachineStore? = null

        /**
         * Goes up whenever a host key is trusted or forgotten (Settings › Build machines), for this launch: a build-machine
         * card made before such a change does nothing (CodeActionCard.MachineRun.keyEpoch). The engine's own pin check on
         * connect stays the real guard. iOS twin: BuildMachineStore.keyEpoch.
         */
        private val keyEpochs = java.util.concurrent.atomic.AtomicInteger(0)
        val keyEpoch: Int get() = keyEpochs.get()

        /** Told (on the caller's thread) whenever [keyEpoch] goes up: a language server a tap started stops then. */
        private val keyListeners = java.util.concurrent.CopyOnWriteArraySet<() -> Unit>()
        fun addHostKeysListener(listener: () -> Unit) { keyListeners += listener }
        fun removeHostKeysListener(listener: () -> Unit) { keyListeners -= listener }

        fun hostKeysChanged() {
            keyEpochs.incrementAndGet()
            keyListeners.forEach { runCatching { it() } }
        }

        /** The app's store, on Code's app data ([CodeStore.application]'s `filesDir/code`). */
        fun application(context: Context): BuildMachineStore = shared ?: synchronized(this) {
            shared ?: BuildMachineStore(File(context.applicationContext.filesDir, "code")).also { shared = it }
        }

        private fun text(file: File): String? =
            runCatching { file.takeIf { it.isFile && it.length() <= MAX_FILE_BYTES }?.readText() }.getOrNull()

        private fun string(row: JsonObject, key: String): String? = (row[key] as? JsonPrimitive)?.takeIf { it.isString }?.content

        private fun load(file: File): List<BuildMachine> {
            val rows = text(file)?.let { runCatching { Json.parseToJsonElement(it) as? JsonArray }.getOrNull() } ?: return emptyList()
            val seen = mutableSetOf<UUID>()
            val out = mutableListOf<BuildMachine>()
            for (row in rows.take(MAX_MACHINES)) {
                val obj = row as? JsonObject ?: continue
                val id = string(obj, "id")?.let { runCatching { UUID.fromString(it) }.getOrNull() }
                    ?.takeIf { string(obj, "id")!!.length == 36 } ?: continue
                val port = (obj["port"] as? JsonPrimitive)?.takeIf { !it.isString }?.intOrNull ?: continue
                val machine = BuildMachine(id, string(obj, "name") ?: continue, string(obj, "host") ?: continue, port,
                    string(obj, "user") ?: continue, string(obj, "workFolder") ?: continue)
                if (BuildMachineIssue.of(machine).isNotEmpty() || !seen.add(id)) continue
                out += machine
            }
            return out
        }

        private fun loadTests(file: File): Map<UUID, TestRecord> {
            val rows = text(file)?.let { runCatching { Json.parseToJsonElement(it) as? JsonObject }.getOrNull() } ?: return emptyMap()
            return rows.mapNotNull { (key, value) ->
                val id = runCatching { UUID.fromString(key) }.getOrNull() ?: return@mapNotNull null
                val obj = value as? JsonObject ?: return@mapNotNull null
                val passed = (obj["passed"] as? JsonPrimitive)?.booleanOrNull ?: return@mapNotNull null
                val at = (obj["at"] as? JsonPrimitive)?.longOrNull ?: return@mapNotNull null
                id to TestRecord(passed, at)
            }.toMap()
        }
    }
}
