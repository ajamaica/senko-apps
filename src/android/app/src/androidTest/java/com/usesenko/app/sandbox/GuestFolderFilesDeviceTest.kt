package com.usesenko.app.sandbox

import android.system.Os
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** On a real kernel: a served name opens as a regular file only, and a FIFO swapped in never stalls the open. */
class GuestFolderFilesDeviceTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext
    private val root by lazy { File(context.cacheDir, "guest-folder-device").apply { deleteRecursively(); mkdirs() } }

    @After fun clean() { root.deleteRecursively() }

    @Test fun aRegularFileOpensWithItsSize() {
        val file = File(root, "page.html").apply { writeText("made up") }
        GuestFolderFiles.openChannel(root, file)!!.use { assertEquals(7L, it.size()) }
    }

    @Test fun aFifoSwappedInAfterTheCheckIsRefusedWithoutWaiting() {
        val file = File(root, "page.html").apply { writeText("made up") }
        val pool = Executors.newSingleThreadExecutor { Thread(it).apply { isDaemon = true } }
        try {
            val opened = pool.submit<Any?> {
                GuestFolderFiles.openChannel(root, file) {
                    file.delete()
                    Os.mkfifo(file.path, 0x180)
                }
            }
            // A blocking open would wait here for a writer that never comes.
            assertNull(opened.get(5, TimeUnit.SECONDS))
        } finally {
            pool.shutdownNow()
        }
    }

    @Test fun aFolderSwappedForALinkAfterTheCheckIsNotFollowed() {
        val css = File(root, "css").apply { mkdirs() }
        val file = File(css, "x.db").apply { writeText("made up") }
        val elsewhere = File(context.cacheDir, "guest-folder-private").apply { deleteRecursively(); mkdirs() }
        File(elsewhere, "x.db").writeText("made-up private")
        try {
            val opened = GuestFolderFiles.openChannel(root, file) {
                java.nio.file.Files.move(css.toPath(), File(root, "moved").toPath())
                java.nio.file.Files.createSymbolicLink(css.toPath(), elsewhere.toPath())
            }
            assertNull(opened)
        } finally {
            elsewhere.deleteRecursively()
        }
    }

    @Test fun aReadDoesNotWaitOnAFifoSwappedInAfterTheCheck() {
        val file = File(root, "notes.md").apply { writeText("made up") }
        val pool = Executors.newSingleThreadExecutor { Thread(it).apply { isDaemon = true } }
        try {
            val read = pool.submit<GuestFolderFiles.Read> {
                GuestFolderFiles.read(root, file) {
                    file.delete()
                    Os.mkfifo(file.path, 0x180)
                }
            }
            assertEquals(GuestFolderFiles.Read.Unreadable, read.get(5, TimeUnit.SECONDS))
        } finally {
            pool.shutdownNow()
        }
    }
}
