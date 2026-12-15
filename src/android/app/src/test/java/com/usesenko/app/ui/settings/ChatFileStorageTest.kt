package com.usesenko.app.ui.settings

import java.io.File
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.Assert.*
import org.junit.Test

class ChatFileStorageTest {
    private fun put(root: File, path: String, bytes: Int): File =
        File(root, path).apply { parentFile.mkdirs(); writeBytes(ByteArray(bytes) { 3 }) }

    private fun storage(root: File, remove: (File) -> Boolean = { it.delete() }) =
        ChatFileStorage(
            File(root, "sessions"), File(root, "media"),
            listOf("runtime", "backups", "alpine").map { File(root, it) },
            File(root, "db"), remove,
        )

    private inline fun fixture(block: (File) -> Unit) {
        val root = Files.createTempDirectory("storage-v1").toFile()
        try { block(root) } finally { root.deleteRecursively() }
    }

    @Test fun preservesAccountingAndClearBoundary() = fixture { root ->
        put(root, "sessions/A/file", 100)
        put(root, "sessions/A/.hidden", 30)
        put(root, "sessions/A/nested/file", 40)
        put(root, "sessions/C/zero", 0)
        put(root, "media/date/A/file", 10)
        put(root, "media/date/A/sub/file", 15)
        put(root, "media/another/A/zero", 0)
        val preserved = listOf(
            put(root, "sessions/B/file", 70), put(root, "sessions/O/file", 23),
            put(root, "media/date/B/file", 20), put(root, "db", 7),
            put(root, "db-wal", 11), put(root, "db-shm", 13),
            put(root, "runtime/file", 17), put(root, "external/keep", 31),
            put(root, "shared/keep", 31),
        ).associateWith { it.readBytes().toList() }
        val store = storage(root)
        val before = store.measure(listOf("C" to null, "B" to null, "A" to "Alpha"))
        assertEquals(listOf("A", "B", "C"), before.chats.map { it.id })
        assertEquals(listOf(180L, 90L, 0L), before.chats.map { it.total })
        assertEquals(31L, before.database)
        assertEquals(17L, before.environment)
        assertFalse(before.incomplete)
        val after = store.clear("A")
        assertEquals(0L, after.files.total)
        assertFalse(after.incomplete)
        listOf("sessions/A", "media/date/A", "media/another/A").forEach {
            assertFalse(File(root, it).exists())
        }
        preserved.forEach { (file, bytes) -> assertEquals(bytes, file.readBytes().toList()) }
    }

    @Test fun failedChildDoesNotStopSiblingOrMediaCleanup() = fixture { root ->
        val blocked = put(root, "sessions/A/blocked", 29)
        val sibling = put(root, "sessions/A/other", 19)
        val media = put(root, "media/date/A/file", 10)
        val store = storage(root) { if (it == blocked) false else it.delete() }
        val result = store.clear("A")
        assertTrue(result.incomplete)
        assertEquals(29L, result.files.workspace)
        assertEquals(0L, result.files.media)
        assertFalse(sibling.exists())
        assertFalse(media.exists())
    }

    @Test fun symlinksNeverMeasureOrDeleteNeighbor() = fixture { root ->
        val sentinel = put(root, "neighbor/keep", 31)
        File(root, "sessions/A").mkdirs()
        File(root, "media/date").mkdirs()
        Files.createSymbolicLink(File(root, "sessions/A/link").toPath(), sentinel.parentFile.toPath())
        Files.createSymbolicLink(File(root, "media/date/A").toPath(), sentinel.parentFile.toPath())
        val store = storage(root)
        assertEquals(0L, store.measureSession("A").files.total)
        store.clear("A")
        assertEquals(List(31) { 3.toByte() }, sentinel.readBytes().toList())
    }

    @Test fun missingRootsAndAllEnvironmentRootsIncludeHiddenFiles() = fixture { root ->
        val store = storage(root)
        val missing = store.measure(listOf("C" to null))
        assertEquals(0L, missing.chats.single().total)
        assertEquals(0L, missing.environment)
        assertFalse(missing.incomplete)
        put(root, "runtime/.hidden/file", 2)
        put(root, "backups/file", 3)
        put(root, "alpine/file", 5)
        assertEquals(10L, store.measure(emptyList()).environment)
    }

    @Test fun linkedWorkspaceRootDoesNotReachNeighbor() = fixture { root ->
        val sentinel = put(root, "neighbor/A/keep", 31)
        Files.createSymbolicLink(File(root, "sessions").toPath(), File(root, "neighbor").toPath())
        val store = storage(root)
        assertEquals(0L, store.measureSession("A").files.total)
        store.clear("A")
        assertEquals(31L, sentinel.length())
    }

    @Test fun cancellationFinishesStartedCleanupWithoutPublishing() = fixture { root ->
        put(root, "sessions/A/file", 29)
        val started = CountDownLatch(1)
        val release = CountDownLatch(1)
        val finished = AtomicBoolean(false)
        val published = AtomicBoolean(false)
        val store = storage(root) {
            started.countDown()
            check(release.await(5, TimeUnit.SECONDS))
            it.delete()
        }
        runBlocking {
            val job = launch(start = CoroutineStart.UNDISPATCHED) {
                withContext(Dispatchers.IO) {
                    store.clear("A")
                    finished.set(true)
                }
                published.set(true)
            }
            try {
                assertTrue(started.await(5, TimeUnit.SECONDS))
                job.cancel()
            } finally { release.countDown() }
            job.join()
        }
        assertTrue(finished.get())
        assertFalse(published.get())
        assertFalse(File(root, "sessions/A").exists())
    }

    @Test fun fileRemovedByAnotherWriterDuringClearCountsAsGone() = fixture { root ->
        val raced = put(root, "sessions/A/raced", 29)
        // The other writer wins: the file is gone and our delete reports failure.
        val result = storage(root) { if (it == raced) { it.delete(); false } else it.delete() }.clear("A")
        assertFalse(result.incomplete)
        assertEquals(0L, result.files.total)
    }

    @Test fun clearRemovesASymlinkNotItsTarget() = fixture { root ->
        val target = put(root, "external/keep", 31)
        val workspace = put(root, "sessions/A/file", 5).parentFile
        val link = File(workspace, "link")
        Files.createSymbolicLink(link.toPath(), target.parentFile.toPath())
        val result = storage(root).clear("A")
        assertFalse(result.incomplete)
        assertFalse(Files.exists(link.toPath(), java.nio.file.LinkOption.NOFOLLOW_LINKS))
        assertEquals(31, target.readBytes().size)
    }
}
