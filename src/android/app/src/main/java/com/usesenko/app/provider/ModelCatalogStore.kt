package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMModel

/** Serves a complete snapshot while one background job refreshes it. */
internal class ModelCatalogStore(
    private val source: Source,
    private val now: () -> Long = System::currentTimeMillis,
    private val enqueue: (() -> Unit) -> Unit,
    private val onFailure: (String, Exception) -> Unit = { _, _ -> },
) {
    data class DiskEntry(val json: String, val savedAt: Long)
    interface Source {
        fun readDisk(): DiskEntry?
        fun readBundled(): String?
        fun fetch(): String?
        fun writeDisk(json: String)
    }

    private data class Snapshot(val catalog: ModelCatalog, val savedAt: Long)
    private var current: Snapshot? = null
    private var refreshing = false

    fun enrich(model: LLMModel): LLMModel = snapshot()?.enrich(model) ?: model
    fun enrich(models: List<LLMModel>): List<LLMModel> {
        val catalog = snapshot() ?: return models
        return models.map(catalog::enrich)
    }

    @Synchronized
    fun snapshot(): ModelCatalog? {
        var bundled = false
        if (current == null) {
            current = attempt("read disk") {
                source.readDisk()?.let { disk -> decode(disk.json, disk.savedAt) }
            }
            if (current == null) {
                current = attempt("read bundle") { source.readBundled()?.let { decode(it, now()) } }
                bundled = current != null
            }
        }
        val snapshot = current ?: return null
        if (bundled || now() - snapshot.savedAt >= TTL_MILLIS) requestRefresh()
        return snapshot.catalog
    }

    /** Called under the store lock; the scheduler must dispatch rather than wait for the job. */
    private fun requestRefresh() {
        if (refreshing) return
        refreshing = true
        try {
            enqueue {
                try {
                    val json = source.fetch() ?: return@enqueue
                    val next = decode(json, now()) ?: return@enqueue
                    synchronized(this) { current = next }
                    // Publishing does not depend on a writable disk cache.
                    attempt("write disk") { source.writeDisk(json) }
                } catch (error: Exception) {
                    onFailure("refresh", error)
                } finally {
                    synchronized(this) { refreshing = false }
                }
            }
        } catch (error: Exception) {
            refreshing = false
            onFailure("schedule refresh", error)
        }
    }

    private fun decode(json: String, savedAt: Long): Snapshot? =
        ModelCatalogDecoder.decode(json)?.let { Snapshot(ModelCatalog(it), savedAt) }

    private inline fun <T> attempt(operation: String, block: () -> T): T? = try {
        block()
    } catch (error: Exception) {
        onFailure(operation, error)
        null
    }

    companion object {
        const val TTL_MILLIS = 48 * 60 * 60 * 1000L
    }
}
