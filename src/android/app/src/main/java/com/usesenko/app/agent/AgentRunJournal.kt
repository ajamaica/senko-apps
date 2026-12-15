package com.usesenko.app.agent

import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest
import java.util.UUID
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject

/** Write-ahead receipts: resuming an interrupted shell never repeats an uncertain device write. */
internal class AgentRunJournal(private val directory: File, sessionId: String, resume: Boolean) {
    @Serializable data class Receipt(val toolId: String, val name: String, val fingerprint: String,
        val output: String? = null, val succeeded: Boolean? = null)
    @Serializable data class Record(val id: String = UUID.randomUUID().toString(), val sessionId: String,
        val state: String = "running", val partialResponse: String = "", val receipts: Map<String, Receipt> = emptyMap())
    private val json = Json { ignoreUnknownKeys = true }
    private val file = File(directory, "session-${hash(sessionId)}.json")
    private val previous = if (resume && file.exists()) runCatching { json.decodeFromString<Record>(file.readText()) }.getOrNull() else null
    val recovered = resume && file.exists()
    @Volatile var record = previous?.copy(state = "running") ?: Record(sessionId = sessionId)
        private set
    val completedSteps: Int get() = record.receipts.values.count { it.output != null }

    init { check(directory.isDirectory || directory.mkdirs()); save(makeCurrent = true) }

    @Synchronized fun beginTool(id: String, name: String, args: String): Receipt? {
        check(record.state == "running") { "This task has stopped. Start a new request to continue." }
        val fingerprint = hash(name + canonical(json.parseToJsonElement(args)).toString())
        if (recovered && name == "shell_execute") {
            val receipt = record.receipts.values.lastOrNull { it.fingerprint == fingerprint }
            if (receipt?.output != null) return receipt
            throw IllegalStateException("This task was interrupted. Review the saved results before requesting another device action; Senko will not repeat an uncertain shell command.")
        }
        record = record.copy(receipts = record.receipts + (id to Receipt(id, name, fingerprint)))
        save() // Persist BEFORE dispatch. A storage failure prevents side effects.
        return null
    }
    @Synchronized fun completeTool(id: String, output: String, succeeded: Boolean) {
        if (record.state != "running") return // A cancelled result remains uncertain.
        val receipt = record.receipts[id] ?: return
        record = record.copy(receipts = record.receipts + (id to receipt.copy(output = output, succeeded = succeeded)))
        save()
    }
    @Synchronized fun checkpoint(response: String) { record = record.copy(partialResponse = response); save() }
    @Synchronized fun finish(state: String, response: String) { record = record.copy(state = state, partialResponse = response); save() }
    private fun save(makeCurrent: Boolean = false) = synchronized(saveLock) {
        val data = json.encodeToString(record).toByteArray()
        fun write(target: File) {
            val temp = File(directory, "${target.name}.tmp")
            temp.outputStream().use { out -> out.write(data); out.fd.sync() }
            Files.move(temp.toPath(), target.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        }
        // Each run owns its record. Late cancellation cleanup cannot overwrite
        // the index of a newer run that has already started in the same chat.
        write(File(directory, "run-${record.id}.json"))
        val currentId = runCatching { json.decodeFromString<Record>(file.readText()).id }.getOrNull()
        if (makeCurrent || currentId == record.id) write(file)
    }
    private fun canonical(value: JsonElement): JsonElement = when (value) {
        is JsonObject -> JsonObject(value.toSortedMap().mapValues { canonical(it.value) })
        is JsonArray -> JsonArray(value.map(::canonical))
        else -> value
    }
    companion object {
        private val saveLock = Any()
        private fun hash(value: String) = MessageDigest.getInstance("SHA-256").digest(value.toByteArray())
            .joinToString("") { "%02x".format(it) }
    }
}
