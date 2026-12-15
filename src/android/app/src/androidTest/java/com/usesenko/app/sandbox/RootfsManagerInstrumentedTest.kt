package com.usesenko.app.sandbox

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.UUID
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Installing the packaged Alpine seed into a throwaway files folder. Assets come from the real
 * app; files, cache and preferences written by the manager stay inside this test's folder.
 */
@RunWith(AndroidJUnit4::class)
class RootfsManagerInstrumentedTest {
    private val target: Context = InstrumentationRegistry.getInstrumentation().targetContext
    private val prefsPrefix = "rootfs-test-${UUID.randomUUID()}-"
    private lateinit var home: File
    private lateinit var context: Context
    private lateinit var manager: RootfsManager

    @Before
    fun prepare() {
        home = File(target.cacheDir, "rootfs-test-${UUID.randomUUID()}").apply { mkdirs() }
        context = object : ContextWrapper(target) {
            override fun getFilesDir(): File = home
            override fun getCacheDir(): File = File(home, "cache").apply { mkdirs() }
            override fun getApplicationContext(): Context = this
            override fun getSharedPreferences(name: String, mode: Int): SharedPreferences =
                target.getSharedPreferences(prefsPrefix + name, mode)
        }
        manager = RootfsManager(context)
    }

    @After
    fun cleanUp() {
        home.deleteRecursively()
        target.deleteSharedPreferences(prefsPrefix + "mirror_settings")
    }

    /** The build may pack the seed with or without its gzip layer; the app accepts either name. */
    private fun seedPackaged() = listOf("alpine-minirootfs.tar.gz", "alpine-minirootfs.tar").any { name ->
        runCatching { target.assets.open(name).close() }.isSuccess
    }

    // Installed flag

    @Test
    fun installedOnlyWithAnAarch64Marker() {
        assertFalse(manager.isInstalled)
        manager.rootfsDir.mkdirs()
        assertFalse(manager.isInstalled)
        val marker = File(manager.rootfsDir, ".arch")
        marker.writeText("x86_64")
        assertFalse(manager.isInstalled)
        marker.writeText("aarch64")
        assertTrue(manager.isInstalled)
    }

    // Install

    @Test
    fun installUnpacksTheSeedAndMakesTheSenkoFolders() {
        assumeTrue("the Alpine seed is not packaged", seedPackaged())
        runBlocking { manager.installIfNeeded() }
        assertTrue(manager.rootfsDir.exists())
        assertTrue(manager.isInstalled)
        assertEquals("aarch64", File(manager.rootfsDir, ".arch").readText().trim())
        listOf("attachments", "offloads", "workspace", "skills", "memory").forEach { name ->
            assertTrue(name, File(manager.rootfsDir, "var/senko/$name").isDirectory)
        }
    }

    @Test
    fun secondInstallDoesNothing() {
        assumeTrue("the Alpine seed is not packaged", seedPackaged())
        runBlocking { manager.installIfNeeded() }
        val marker = File(manager.rootfsDir, ".arch")
        val first = marker.lastModified()
        Thread.sleep(50)
        runBlocking { manager.installIfNeeded() }
        assertEquals(first, marker.lastModified())
    }

    @Test
    fun brokenInstallIsRefusedAndUserFilesKept() {
        manager.rootfsDir.mkdirs()
        val keep = File(manager.rootfsDir, "keep.txt").apply { writeText("user data") }
        try {
            runBlocking { manager.installIfNeeded() }
            fail("an existing, unmarked root folder was installed over")
        } catch (_: IllegalStateException) {
        }
        assertEquals("user data", keep.readText())
    }

    // Session folders

    @Test
    fun sessionFoldersAreCreated() {
        val id = "session-${UUID.randomUUID()}"
        manager.ensureSessionDirs(id)
        val session = File(home, "senko-sessions/$id")
        assertTrue(session.exists())
        listOf("attachments", "offloads", "workspace", "browser").forEach { assertTrue(it, File(session, it).isDirectory) }
    }

    @Test
    fun sessionFoldersCanBeEnsuredTwice() {
        manager.ensureSessionDirs("idempotent-session")
        manager.ensureSessionDirs("idempotent-session")
        assertTrue(File(home, "senko-sessions/idempotent-session").exists())
    }

    // Archive reading on the device

    private fun tar(vararg entries: Pair<String, String?>): ByteArray {
        val out = ByteArrayOutputStream()
        for ((name, content) in entries) {
            val data = content?.toByteArray() ?: ByteArray(0)
            val header = ByteArray(512)
            fun put(offset: Int, value: String) = value.toByteArray().copyInto(header, offset)
            put(0, name)
            put(100, if (content == null) "0000755" else "0000644")
            put(108, "0000000")
            put(116, "0000000")
            put(124, data.size.toString(8).padStart(11, '0'))
            put(136, "00000000000")
            header[156] = (if (content == null) '5' else '0').code.toByte()
            put(257, "ustar\u0000")
            put(263, "00")
            " ".repeat(8).toByteArray().copyInto(header, 148)
            put(148, header.sumOf { it.toInt() and 0xff }.toString(8).padStart(6, '0') + "\u0000 ")
            out.write(header)
            out.write(data)
            if (data.size % 512 != 0) out.write(ByteArray(512 - data.size % 512))
        }
        out.write(ByteArray(1024))
        return out.toByteArray()
    }

    private fun gzip(bytes: ByteArray): ByteArray = ByteArrayOutputStream().also { out -> GZIPOutputStream(out).use { it.write(bytes) } }.toByteArray()

    private fun freshFolder() = File(home, "extract-${UUID.randomUUID()}").apply { mkdirs() }

    @Test
    fun compressedArchiveWithNestedFolder() {
        val folder = freshFolder()
        val archive = gzip(tar("hello.txt" to "Hello from tar!", "subdir/" to null, "subdir/nested.txt" to "Nested content"))
        GZIPInputStream(ByteArrayInputStream(archive)).use { manager.extractTar(it, folder) }
        assertEquals("Hello from tar!", File(folder, "hello.txt").readText())
        assertTrue(File(folder, "subdir").isDirectory)
        assertEquals("Nested content", File(folder, "subdir/nested.txt").readText())
    }

    @Test
    fun emptyArchiveExtractsNothing() {
        val folder = freshFolder()
        manager.extractTar(ByteArrayInputStream(ByteArray(1024)), folder)
        assertEquals(0, folder.list()!!.size)
    }

    @Test
    fun largeFileIsReadBackWhole() {
        val folder = freshFolder()
        val content = "A".repeat(10_000)
        manager.extractTar(ByteArrayInputStream(tar("large.txt" to content)), folder)
        assertEquals(content, File(folder, "large.txt").readText())
    }

    // Shared instance

    @Test
    fun sharedInstanceIsReused() {
        assertSame(RootfsManager.getInstance(target), RootfsManager.getInstance(target))
    }
}
