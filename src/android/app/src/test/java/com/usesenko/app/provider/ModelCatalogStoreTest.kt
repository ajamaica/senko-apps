package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMModel
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class ModelCatalogStoreTest {
    private fun json(context: Int) = """{"test":{"models":{"m":{"limit":{"context":$context}}}}}"""
    private val model = LLMModel("m", "My model", "Custom")

    private class Source : ModelCatalogStore.Source {
        var disk: ModelCatalogStore.DiskEntry? = null
        var bundle: String? = null
        var network: String? = null
        var diskReads = 0
        var bundleReads = 0
        var fetches = 0
        var diskError = false
        var networkError = false
        var writeError = false
        val writes = mutableListOf<String>()
        override fun readDisk(): ModelCatalogStore.DiskEntry? {
            diskReads++
            if (diskError) throw IOException("disk unavailable")
            return disk
        }
        override fun readBundled(): String? { bundleReads++; return bundle }
        override fun fetch(): String? {
            fetches++
            if (networkError) throw IOException("offline")
            return network
        }
        override fun writeDisk(json: String) {
            if (writeError) throw IOException("read only")
            writes.add(json)
        }
    }

    @Test fun `fresh disk is indexed once and expires exactly at the TTL`() {
        val source = Source().apply { disk = ModelCatalogStore.DiskEntry(json(100), 1_000) }
        var now = 1_000L
        val jobs = ArrayDeque<() -> Unit>()
        val store = ModelCatalogStore(source, { now }, { jobs.addLast(it) })
        val snapshot = store.snapshot()
        assertEquals(100, store.enrich(model).contextWindow)
        assertSame(snapshot, store.snapshot())
        assertEquals(1, source.diskReads)
        assertEquals(0, source.bundleReads)
        now += ModelCatalogStore.TTL_MILLIS - 1
        assertSame(snapshot, store.snapshot())
        assertTrue(jobs.isEmpty())
        now++
        assertSame(snapshot, store.snapshot())
        assertEquals(1, jobs.size)
    }

    @Test fun `bundle is served immediately and refresh replaces catalog for single and bulk lookups`() {
        val source = Source().apply { bundle = json(100); network = json(900) }
        val jobs = ArrayDeque<() -> Unit>()
        val store = ModelCatalogStore(source, { 2_000 }, { jobs.addLast(it) })
        val old = store.snapshot()
        assertEquals(100, store.enrich(model).contextWindow)
        assertEquals(listOf(store.enrich(model)), store.enrich(listOf(model)))
        assertEquals(1, jobs.size)
        assertEquals(0, source.fetches)
        jobs.removeFirst().invoke()
        assertNotSame(old, store.snapshot())
        assertEquals(900, store.enrich(model).contextWindow)
        assertEquals(listOf(store.enrich(model)), store.enrich(listOf(model)))
        assertEquals(listOf(json(900)), source.writes)
        assertTrue(jobs.isEmpty())
    }

    @Test fun `missing or malformed disk falls back to bundle without publishing an invalid snapshot`() {
        for (disk in listOf<String?>(null, "", "{}", "broken", """{"bad":42}""")) {
            val source = Source().apply {
                this.disk = disk?.let { ModelCatalogStore.DiskEntry(it, 0) }
                bundle = json(123)
            }
            val store = ModelCatalogStore(source, { 1_000 }, {})
            assertEquals(123, store.enrich(model).contextWindow)
        }
        val source = Source().apply { diskError = true; bundle = json(456) }
        assertEquals(456, ModelCatalogStore(source, { 1_000 }, {}).enrich(model).contextWindow)
    }

    @Test fun `unavailable local catalog keeps caller values and retries loading after initialization`() {
        val source = Source()
        val jobs = ArrayDeque<() -> Unit>()
        val store = ModelCatalogStore(source, { 1_000 }, { jobs.addLast(it) })
        val models = listOf(model)
        assertNull(store.snapshot())
        assertSame(model, store.enrich(model))
        assertSame(models, store.enrich(models))
        assertTrue(jobs.isEmpty())
        source.bundle = json(300)
        assertEquals(300, store.enrich(model).contextWindow)
        assertEquals(1, jobs.size)
    }

    @Test fun `invalid missing and failed refresh retain stale snapshot and permit retry`() {
        for (reply in listOf<String?>(null, "", "{}", "not json", "throw")) {
            val source = Source().apply {
                disk = ModelCatalogStore.DiskEntry(json(100), 0)
                network = reply
                networkError = reply == "throw"
            }
            val jobs = ArrayDeque<() -> Unit>()
            val store = ModelCatalogStore(source, { ModelCatalogStore.TTL_MILLIS }, { jobs.addLast(it) })
            val old = store.snapshot()
            jobs.removeFirst().invoke()
            assertTrue(source.writes.isEmpty())
            assertSame(old, store.snapshot())
            assertEquals(1, jobs.size)
            source.network = json(200)
            source.networkError = false
            jobs.removeFirst().invoke()
            assertEquals(200, store.enrich(model).contextWindow)
        }
    }

    @Test fun `failed persistence does not discard a successful refresh`() {
        val source = Source().apply { bundle = json(100); network = json(900); writeError = true }
        val jobs = ArrayDeque<() -> Unit>()
        val failures = mutableListOf<String>()
        val store = ModelCatalogStore(source, { 1_000 }, { jobs.addLast(it) }, { operation, _ -> failures.add(operation) })
        store.snapshot()
        jobs.removeFirst().invoke()
        assertEquals(900, store.enrich(model).contextWindow)
        assertEquals(listOf("write disk"), failures)
        assertTrue(jobs.isEmpty())
    }

    @Test fun `concurrent stale readers queue only one refresh and keep the same snapshot`() {
        val source = Source().apply { disk = ModelCatalogStore.DiskEntry(json(100), 0); network = json(200) }
        val jobs = ConcurrentLinkedQueue<() -> Unit>()
        val store = ModelCatalogStore(source, { ModelCatalogStore.TTL_MILLIS }, { jobs.add(it) })
        val pool = Executors.newFixedThreadPool(8)
        try {
            val futures = (0 until 40).map { pool.submit<ModelCatalog?> { store.snapshot() } }
            val snapshots = futures.map { it.get(5, TimeUnit.SECONDS) }
            snapshots.forEach { assertSame(snapshots.first(), it) }
            assertEquals(1, jobs.size)
            assertEquals(1, source.diskReads)
            jobs.remove().invoke()
            assertEquals(200, store.enrich(model).contextWindow)
            assertTrue(jobs.isEmpty())
        } finally {
            pool.shutdownNow()
        }
    }

    @Test fun `failed dispatch clears refresh state so a later stale read can retry`() {
        val source = Source().apply { disk = ModelCatalogStore.DiskEntry(json(100), 0) }
        var attempts = 0
        val store = ModelCatalogStore(source, { ModelCatalogStore.TTL_MILLIS }, { attempts++; throw IOException("dispatch failed") })
        repeat(2) { assertEquals(100, store.enrich(model).contextWindow) }
        assertEquals(2, attempts)
    }
}
