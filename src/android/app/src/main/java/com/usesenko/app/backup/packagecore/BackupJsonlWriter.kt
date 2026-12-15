package com.usesenko.app.backup

import java.io.BufferedOutputStream
import java.io.File
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** Shards complete UTF-8 records; a single oversized record remains intact. */
class BackupJsonlWriter(private val directory: File, private val baseName: String, private val maxShardBytes: Int = BackupFormat.MAX_SHARD_BYTES) : AutoCloseable {
    var writtenRecords = 0
        private set
    var totalBytes = 0L
        private set
    private val paths = mutableListOf<String>()
    val shardPaths: List<String> get() = paths.toList()
    val isEmpty: Boolean get() = writtenRecords == 0
    private var sink: BufferedOutputStream? = null
    private var shardBytes = 0L

    fun write(type: String, version: Int = 1, payload: JsonElement) {
        val record = (buildJsonObject { put("t", type); put("v", version); put("d", payload) }.toString() + "\n").toByteArray(Charsets.UTF_8)
        if (sink != null && shardBytes > 0 && shardBytes + record.size > maxShardBytes) close()
        if (sink == null) {
            directory.mkdirs()
            val name = if (paths.isEmpty()) "$baseName.jsonl" else "$baseName-${(paths.size + 1).toString().padStart(4, '0')}.jsonl"
            sink = File(directory, name).outputStream().buffered()
            paths += name
            shardBytes = 0
        }
        sink!!.write(record)
        shardBytes += record.size
        totalBytes += record.size
        writtenRecords++
    }
    override fun close() { sink?.close(); sink = null }
}
