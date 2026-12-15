package com.usesenko.app.share

import android.os.Build
import android.os.ParcelFileDescriptor
import android.system.Os
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertNull
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.io.FileInputStream

/** On a real kernel: an open descriptor named through /proc is never read as a shared file. */
class ShareFilePolicyDeviceTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext
    private val roots get() = ShareFilePolicy.privateRoots(context)
    private val held = mutableListOf<ParcelFileDescriptor>()

    @org.junit.After fun close() { held.forEach { runCatching { it.close() } } }

    @Test fun anOpenPrivateFileThroughProcIsRefused() {
        val secret = File(context.filesDir, "share-policy-secret.txt").apply { writeText("private") }
        FileInputStream(secret).use { stream ->
            val fd = ParcelFileDescriptor.dup(stream.fd).also { held += it }.fd
            assertNull(ShareFilePolicy.readable("/proc/self/fd/$fd", roots))
            assertNull(ShareFilePolicy.open("/proc/self/fd/$fd", roots))
        }
        secret.delete()
    }

    @Test fun aDeletedButOpenFileIsRefused() {
        val gone = File(context.cacheDir, "share-policy-gone.txt").apply { writeText("private") }
        FileInputStream(gone).use { stream ->
            gone.delete()
            val fd = ParcelFileDescriptor.dup(stream.fd).also { held += it }.fd
            assertNull(ShareFilePolicy.open("/proc/self/fd/$fd", roots))
        }
    }

    @Test fun aMemfdIsRefused() {
        assumeTrue(Build.VERSION.SDK_INT >= Build.VERSION_CODES.R)
        val memfd = Os.memfd_create("share-policy", 0)
        try {
            Os.write(memfd, "private".toByteArray(), 0, 7)
            val fd = ParcelFileDescriptor.dup(memfd).also { held += it }.fd
            assertNull(ShareFilePolicy.open("/proc/self/fd/$fd", roots))
        } finally { Os.close(memfd) }
    }

    @Test fun aFifoIsRefusedWithoutBlocking() {
        val fifo = File(context.cacheDir, "share-policy-fifo").apply { delete() }
        Os.mkfifo(fifo.path, 0x180)
        try {
            val result = java.util.concurrent.Executors.newSingleThreadExecutor().submit<Boolean> {
                ShareFilePolicy.openVerified(fifo, emptyList()) == null
            }
            // Before, opening a FIFO waited for a writer that never comes.
            org.junit.Assert.assertTrue(result.get(5, java.util.concurrent.TimeUnit.SECONDS))
        } finally { fifo.delete() }
    }

    @Test fun senkosOwnFilesAreRefusedWhenOpened() {
        val secret = File(context.filesDir, "share-policy-own.txt").apply { writeText("private") }
        assertNull(ShareFilePolicy.open(secret.path, roots))
        secret.delete()
    }
}
