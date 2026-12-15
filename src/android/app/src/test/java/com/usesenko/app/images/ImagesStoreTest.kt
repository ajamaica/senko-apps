package com.usesenko.app.images

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.nio.file.Files
import java.util.UUID

class ImagesStoreTest {
    @get:Rule val temporary = TemporaryFolder()
    private fun root() = temporary.newFolder().canonicalFile
    @Test fun uuidStorageNeverUsesTitleAndReopens() {
        val root = root(); val store = ImagesStore(root)
        val a = store.create(byteArrayOf(1, 2), "Same title")
        val b = store.create(byteArrayOf(3), "Same title")
        assertNotEquals(a.id, b.id)
        assertArrayEquals(byteArrayOf(1, 2), ImagesStore(root).read(a.id))
        assertTrue(File(root, "${a.id}.pcraft").exists())
        assertEquals(2, store.list().size)
    }
    @Test fun rejectsUnsafeTitles() {
        listOf("", " ", "..", "a/b", "a\\b", "a\nb", "a".repeat(81), "a\u202eb").forEach { name ->
            assertTrue(name, runCatching { ImagesStore.title(name) }.isFailure)
        }
    }
    @Test fun failedAtomicReplacementPreservesPriorBytesAndRemovesTemporary() {
        val root = root(); val store = ImagesStore(root)
        val project = store.create(byteArrayOf(1, 2, 3), "Original")
        assertTrue(runCatching { store.replace(File(root, "${project.id}.pcraft"), byteArrayOf(9)) { error("disk failure") } }.isFailure)
        assertArrayEquals(byteArrayOf(1, 2, 3), store.read(project.id))
        assertFalse(root.listFiles()!!.any { it.name.endsWith(".tmp") })
    }
    @Test fun symlinkProjectAndRootRejectedWithoutTouchingTarget() {
        val root = root(); val store = ImagesStore(root)
        val source = temporary.newFile().canonicalFile.apply { writeBytes(byteArrayOf(7)) }
        val id = UUID.randomUUID()
        Files.createSymbolicLink(File(root, "$id.pcraft").toPath(), source.toPath())
        assertTrue(runCatching { store.read(id) }.isFailure)
        assertTrue(runCatching { store.delete(id) }.isFailure)
        val link = File(root, "link")
        Files.createSymbolicLink(link.toPath(), root.toPath())
        assertTrue(runCatching { ImagesStore(link).list() }.isFailure)
        assertArrayEquals(byteArrayOf(7), source.readBytes())
    }
    @Test fun renameDeleteAndSaveReceipt() {
        val store = ImagesStore(root()); val p = store.create(byteArrayOf(1), "Before")
        store.rename(p.id, "After")
        assertEquals("After", store.list().single().title)
        val identity = ImageIdentity(p.id, 42, 8)
        assertEquals(identity, store.save(identity, byteArrayOf(2)).identity)
        store.delete(p.id)
        assertTrue(store.list().isEmpty())
        assertTrue(runCatching { store.save(identity, byteArrayOf(3)) }.isFailure)
    }
    @Test fun oversizedStreamIsRejectedEvenWithoutProviderSize() {
        val input = object : java.io.InputStream() {
            var remaining = ImagesStore.MAX_BYTES + 1
            override fun read(): Int = if (remaining-- > 0) 0 else -1
            override fun read(b: ByteArray, off: Int, len: Int): Int {
                if (remaining <= 0) return -1
                val n = minOf(len, remaining); remaining -= n; return n
            }
        }
        assertTrue(runCatching { ImagesStore.readBounded(input) }.isFailure)
    }
    @Test fun staleReceiptCannotMarkNewSessionOrRevisionSaved() {
        val identity = ImageIdentity(UUID.randomUUID(), 10, 2)
        val receipt = ImageSaveReceipt(identity)
        assertFalse(ImagesState(identity = identity, saved = receipt).dirty)
        assertTrue(ImagesState(identity = identity.copy(session = 11), saved = receipt).dirty)
        assertTrue(ImagesState(identity = identity.copy(revision = 3), saved = receipt).dirty)
    }
    @Test fun saveRejectsExternalReplacementAndPreservesIt() {
        val root = root(); val store = ImagesStore(root)
        val project = store.create(byteArrayOf(1), "Changed externally")
        val fingerprint = ImagesStore.fingerprint(store.read(project.id))
        File(root,"${project.id}.pcraft").writeBytes(byteArrayOf(2))
        val failure = runCatching { store.save(ImageIdentity(project.id,1,2),byteArrayOf(3),fingerprint) }.exceptionOrNull()
        assertTrue(failure?.message?.startsWith("stale_revision") == true)
        assertArrayEquals(byteArrayOf(2),store.read(project.id))
        assertFalse(root.listFiles()!!.any { it.name.endsWith(".tmp") })
    }
}
