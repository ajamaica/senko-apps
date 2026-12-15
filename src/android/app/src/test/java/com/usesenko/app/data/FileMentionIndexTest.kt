package com.usesenko.app.data

import kotlinx.coroutines.*
import kotlinx.coroutines.test.*
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

@OptIn(ExperimentalCoroutinesApi::class)
class FileMentionIndexTest {
    @get:Rule val temporary = TemporaryFolder()
    private val dispatcher = StandardTestDispatcher()
    private var now = 1000L

    @Before fun setup() { Dispatchers.setMain(dispatcher) }
    @After fun tearDown() { Dispatchers.resetMain() }

    private fun file(path: String) = File(temporary.root, path).apply {
        checkNotNull(parentFile).mkdirs()
        writeText(path)
    }

    @Test fun `cache expiry and forced refresh replace deleted entries`() = runTest(dispatcher) {
        val first = file("workspace/a/first")
        val index = FileMentionIndex(temporary.root, cacheTtlMs = 30, scope = this, clock = { now })
        index.refreshIfNeeded("a")
        assertTrue(index.isScanning.value)
        advanceUntilIdle()
        assertFalse(index.isScanning.value)
        assertTrue(index.entries.value.any { it.linuxPath.endsWith("/first") })
        first.delete()
        file("workspace/a/second")
        now += 29
        index.refreshIfNeeded("a")
        advanceUntilIdle()
        assertTrue(index.entries.value.any { it.linuxPath.endsWith("/first") })
        now++
        index.refreshIfNeeded("a")
        advanceUntilIdle()
        assertFalse(index.entries.value.any { it.linuxPath.endsWith("/first") })
        assertTrue(index.entries.value.any { it.linuxPath.endsWith("/second") })
        file("workspace/a/third")
        index.refresh("a")
        advanceUntilIdle()
        assertTrue(index.entries.value.any { it.linuxPath.endsWith("/third") })
    }

    @Test fun `session switch scans new roots within cache TTL`() = runTest(dispatcher) {
        file("workspace/a/first")
        file("attachments/b/second")
        val index = FileMentionIndex(temporary.root, scope = this, clock = { now })
        index.refreshIfNeeded("a")
        advanceUntilIdle()
        index.refreshIfNeeded("b")
        advanceUntilIdle()
        assertTrue(index.entries.value.any { it.linuxPath == "/var/senko/attachments/b/second" })
        assertFalse(index.entries.value.any { it.linuxPath.contains("/workspace/a") })
    }

    @Test fun `empty scans are retried and identical in flight refreshes coalesce`() = runTest(dispatcher) {
        var calls = 0
        lateinit var index: FileMentionIndex
        index = FileMentionIndex(temporary.root, mountsProvider = {
            calls++
            if (calls == 1) index.refreshIfNeeded("a")
            emptyList()
        }, scope = this, clock = { now })
        index.refreshIfNeeded("a")
        advanceUntilIdle()
        assertEquals(1, calls)
        assertTrue(index.entries.value.isEmpty())
        file("workspace/a/new")
        index.refreshIfNeeded("a")
        advanceUntilIdle()
        assertEquals(2, calls)
        assertTrue(index.entries.value.any { it.linuxPath.endsWith("/new") })
    }

    @Test fun `cancelled scan cannot publish stale mounts or clear replacement scanning state`() = runTest(dispatcher) {
        file("workspace/a/old")
        file("workspace/b/new")
        var calls = 0
        lateinit var index: FileMentionIndex
        index = FileMentionIndex(temporary.root, mountsProvider = {
            calls++
            if (calls == 1) {
                index.refresh("b")
                listOf(FileMentionIndex.MountEntry("stale", temporary.root))
            } else emptyList()
        }, scope = this, clock = { now })
        val scanning = mutableListOf<Boolean>()
        backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) {
            index.isScanning.collect { scanning += it }
        }
        index.refresh("a")
        advanceUntilIdle()
        assertEquals(listOf(false, true, false), scanning)
        assertTrue(index.entries.value.any { it.linuxPath.endsWith("/b/new") })
        assertFalse(index.entries.value.any { it.mountName == "stale" })
    }

    @Test fun `layers publish progressively and duplicate mount paths use latest metadata`() = runTest(dispatcher) {
        file("workspace/a/local")
        file("shared/common")
        val mount = checkNotNull(file("external/one").parentFile)
        val replacement = checkNotNull(file("other/two").parentFile)
        val index = FileMentionIndex(temporary.root, mountsProvider = {
            listOf(FileMentionIndex.MountEntry("files", mount), FileMentionIndex.MountEntry("files", replacement))
        }, scope = this, clock = { now })
        val snapshots = mutableListOf<List<FileMentionIndex.Entry>>()
        backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) {
            index.entries.collect { snapshots += it }
        }
        index.refresh("a")
        advanceUntilIdle()
        assertEquals(5, snapshots.size) // empty, session, shared, each mount
        assertTrue(snapshots[1].all { it.scope == FileMentionIndex.Scope.WORKSPACE })
        assertTrue(snapshots[2].any { it.scope == FileMentionIndex.Scope.SHARED })
        val roots = index.entries.value.filter { it.linuxPath == "/var/senko/mounts/files" }
        assertEquals(1, roots.size)
        assertEquals(replacement.lastModified(), roots.single().modifiedAt)
        assertTrue(index.entries.value.any { it.linuxPath == "/var/senko/mounts/files/one" })
        assertTrue(index.entries.value.any { it.linuxPath == "/var/senko/mounts/files/two" })
    }

    @Test fun `global budget applies across layers with explicit mount root exception`() = runTest(dispatcher) {
        repeat(FileMentionIndex.GLOBAL_SCAN_BUDGET) { file("workspace/a/$it") }
        file("shared/overflow")
        val external = checkNotNull(file("external/overflow").parentFile)
        val index = FileMentionIndex(temporary.root,
            mountsProvider = { listOf(FileMentionIndex.MountEntry("files", external)) }, scope = this)
        index.refresh("a")
        advanceUntilIdle()
        assertEquals(FileMentionIndex.GLOBAL_SCAN_BUDGET + 1, index.entries.value.size)
        assertFalse(index.entries.value.any { it.linuxPath.endsWith("/overflow") })
        assertEquals(1, index.entries.value.count { it.scope == FileMentionIndex.Scope.MOUNT })
    }

    @Test fun `already cancelled scope does not leave scanning stuck`() = runTest(dispatcher) {
        val stopped = CoroutineScope(Job().apply { cancel() } + dispatcher)
        val index = FileMentionIndex(temporary.root, scope = stopped)
        index.refresh("a")
        advanceUntilIdle()
        assertFalse(index.isScanning.value)
        assertTrue(index.entries.value.isEmpty())
    }
}
