package com.usesenko.app.agent

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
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

/**
 * Write-ahead receipts: resuming an interrupted shell never repeats an uncertain device write.
 *
 * A chat's record is one file. Its first line is the whole record as the run found it; while the run goes on, each
 * step adds one line (a tool begun, a tool's result, the reply's text so far), so a step costs its own size and not
 * the size of everything before it. When the run ends the file is written again as the one finished record.
 *
 * The record is put on the disk when the run starts and when it ends. The lines between are left to the system to
 * write out: they outlive the app being stopped, and after a sudden power loss a resumed run finds a shorter record,
 * where a shell command with no stored result is refused, as one that was begun and never finished is.
 */
internal class AgentRunJournal(private val directory: File, private val sessionId: String, resume: Boolean) {
    @Serializable data class Receipt(val toolId: String, val name: String, val fingerprint: String,
        val output: String? = null, val succeeded: Boolean? = null)
    @Serializable data class Record(val id: String = UUID.randomUUID().toString(), val sessionId: String,
        val state: String = "running", val partialResponse: String = "", val receipts: Map<String, Receipt> = emptyMap())
    /** One line after the first: [begin] a tool begun; [done] its result; [text] the whole reply so far, or [more] added to it. */
    @Serializable private data class Step(val begin: Receipt? = null, val done: Receipt? = null,
        val text: String? = null, val more: String? = null)

    private val file = File(directory, "session-${hash(sessionId)}.json")
    val recovered = resume && file.exists()
    val id: String
    private var state = "running"
    private var partial = ""
    private val receipts = LinkedHashMap<String, Receipt>()
    @Volatile var completedSteps = 0
        private set
    /** Open while the run goes on; steps are added through it. */
    private var steps: FileOutputStream? = null

    /** The record as it stands. Built on request; a step does not need it. */
    val record: Record get() = synchronized(this) { Record(id, sessionId, state, partial, LinkedHashMap(receipts)) }

    init {
        check(directory.isDirectory || directory.mkdirs())
        val previous = if (recovered) runCatching { read(file) }.getOrNull() else null
        id = previous?.id ?: UUID.randomUUID().toString()
        if (previous != null) {
            partial = previous.partialResponse
            receipts.putAll(previous.receipts)
            completedSteps = receipts.values.count { it.output != null }
        }
        // Earlier versions also kept one file for each run, which nothing read.
        directory.listFiles { _, name -> name.startsWith("run-") }?.forEach { it.delete() }
        steps = synchronized(saveLock) { replace(keepOpen = true) }
    }

    @Synchronized fun beginTool(id: String, name: String, args: String): Receipt? {
        check(state == "running") { "This task has stopped. Start a new request to continue." }
        val fingerprint = hash(name + canonical(json.parseToJsonElement(args)).toString())
        if (recovered && name == "shell_execute") {
            val receipt = receipts.values.lastOrNull { it.fingerprint == fingerprint }
            if (receipt?.output != null) return receipt
            throw IllegalStateException("This task was interrupted. Review the saved results before requesting another device action; Senko will not repeat an uncertain shell command.")
        }
        val receipt = Receipt(id, name, fingerprint)
        // Written BEFORE dispatch. A storage failure prevents side effects.
        add(Step(begin = receipt))
        if (receipts.put(id, receipt)?.output != null) completedSteps--
        return null
    }
    @Synchronized fun completeTool(id: String, output: String, succeeded: Boolean) {
        if (state != "running") return // A cancelled result remains uncertain.
        val receipt = receipts[id] ?: return
        val finished = receipt.copy(output = output, succeeded = succeeded)
        add(Step(done = finished))
        receipts[id] = finished
        if (receipt.output == null) completedSteps++
    }
    @Synchronized fun checkpoint(response: String) {
        if (response == partial) return
        val step = if (response.startsWith(partial)) Step(more = response.substring(partial.length)) else Step(text = response)
        partial = response
        if (state == "running") add(step) else settle()
    }
    @Synchronized fun finish(state: String, response: String) {
        this.state = state
        partial = response
        settle()
    }

    private fun add(step: Step) {
        val out = steps ?: throw IOException("The run record is closed")
        out.write((json.encodeToString(step) + "\n").toByteArray())
    }

    /** The finished record takes the file's place, unless a newer run of this chat already owns the file. */
    private fun settle() = synchronized(saveLock) {
        steps?.let { runCatching { it.close() } }
        steps = null
        // Late cancellation cleanup cannot overwrite the record of a newer run that has already started in the same chat.
        val current = file.bufferedReader().use { it.readLine() }?.let { line -> runCatching { json.decodeFromString<Record>(line).id }.getOrNull() }
        if (current == id) replace(keepOpen = false)
    }

    /** Writes the whole record to the disk as one line and puts it in the file's place. */
    private fun replace(keepOpen: Boolean): FileOutputStream? {
        val temp = File(directory, "${file.name}.$id.tmp")
        val out = FileOutputStream(temp)
        try {
            out.write((json.encodeToString(Record(id, sessionId, state, partial, receipts)) + "\n").toByteArray())
            out.fd.sync()
            Files.move(temp.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        } catch (failure: Throwable) {
            runCatching { out.close() }
            temp.delete()
            throw failure
        }
        if (keepOpen) return out
        out.close()
        return null
    }

    private fun canonical(value: JsonElement): JsonElement = when (value) {
        is JsonObject -> JsonObject(value.toSortedMap().mapValues { canonical(it.value) })
        is JsonArray -> JsonArray(value.map(::canonical))
        else -> value
    }
    companion object {
        private val saveLock = Any()
        private val json = Json { ignoreUnknownKeys = true }
        private const val HEX = "0123456789abcdef"
        private fun hash(value: String): String {
            val digest = MessageDigest.getInstance("SHA-256").digest(value.toByteArray())
            return buildString(digest.size * 2) { for (byte in digest) { append(HEX[(byte.toInt() shr 4) and 15]); append(HEX[byte.toInt() and 15]) } }
        }

        /**
         * The record [file] holds: its first line, then each step after it. A last line cut short (the app stopped
         * while writing it) ends the reading there. Throws when the first line is not a record.
         */
        fun read(file: File): Record? = file.bufferedReader().use { reader ->
            val first = json.decodeFromString<Record>(reader.readLine() ?: return null)
            var partial = first.partialResponse
            val receipts = LinkedHashMap(first.receipts)
            while (true) {
                val line = reader.readLine() ?: break
                val step = runCatching { json.decodeFromString<Step>(line) }.getOrNull() ?: break
                step.begin?.let { receipts[it.toolId] = it }
                step.done?.let { receipts[it.toolId] = it }
                step.text?.let { partial = it }
                step.more?.let { partial += it }
            }
            first.copy(partialResponse = partial, receipts = receipts)
        }
    }
}
