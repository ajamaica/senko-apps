package com.usesenko.app.publish

import android.system.Os
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.file.Files

/**
 * The directory the app really packs through. It needs a device: the unit tests run the same
 * packer on a stand-in, so these are the only tests of the descriptor calls themselves.
 */
@RunWith(AndroidJUnit4::class)
class DescriptorPublishDirectoryTest {
    private lateinit var root: File

    @Before fun setUp() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        root = Files.createTempDirectory(context.cacheDir.toPath(), "publish-").toFile().canonicalFile
    }

    @After fun tearDown() { root.deleteRecursively() }

    private fun directory(path: String) = File(root, path).apply { mkdirs() }
    private fun open(path: String) = PublishFolders.open(listOf("/var/senko/workspace" to directory("workspace").path), path, DescriptorPublishDirectory::open)

    @Test fun packsAFolderThroughItsDescriptor() {
        directory("workspace/app/img").also { File(it, "logo.png").writeText("png") }
        File(root, "workspace/app/index.html").writeText("<p>hi</p>")
        File(root, "workspace/app/.env").writeText("secret")
        val packed = open("/var/senko/workspace/app")!!.use { PublishPacker.pack(it, "app") }
        assertEquals(listOf("img/logo.png", "index.html"), packed.files.map { it.path })
        assertEquals("<p>hi</p>", String(packed.files[1].data))
        assertEquals(listOf(".env"), packed.skipped)
    }

    @Test fun aLinkOnThePathOrAsTheMountIsRefused() {
        val memory = directory("memory").also { File(it, "index.html").writeText("private") }
        directory("workspace/real")
        Os.symlink(memory.path, File(root, "workspace/linked").path)
        Os.symlink(memory.path, File(root, "workspace/real/app").path)
        assertNull(open("/var/senko/workspace/linked"))
        assertNull(open("/var/senko/workspace/real/app"))
        assertNotNull(open("/var/senko/workspace/real")?.also { it.close() })
        Os.symlink(memory.path, File(root, "mount-link").path)
        assertNull(DescriptorPublishDirectory.open(File(root, "mount-link").path))
    }

    @Test(timeout = 20_000) fun aPipeAndALinkInsideAreSkippedAndNeverRead() {
        val app = directory("workspace/app").also { File(it, "index.html").writeText("x") }
        Os.mkfifo(File(app, "pipe.txt").path, 0x180)
        Os.symlink("/proc/self/environ", File(app, "environ.txt").path)
        val packed = open("/var/senko/workspace/app")!!.use { PublishPacker.pack(it, "app") }
        assertEquals(listOf("index.html"), packed.files.map { it.path })
        assertEquals(listOf("environ.txt", "pipe.txt"), packed.skipped)
    }

    @Test(timeout = 20_000) fun aFileSwappedForAPipeOrALinkWhileReadingIsFolderChanged() {
        for (swap in listOf<(File) -> Unit>({ Os.mkfifo(it.path, 0x180) }, { Os.symlink("/proc/self/environ", it.path) })) {
            val app = directory("workspace/app").also { File(it, "index.html").writeText("x"); File(it, "data.txt").writeText("x") }
            try {
                open("/var/senko/workspace/app")!!.use { opened ->
                    PublishPacker.pack(opened, "app") { path -> if (path == "data.txt") File(app, path).let { it.delete(); swap(it) } }
                }
                fail("Packed a swapped file")
            } catch (e: PublishException) {
                assertEquals("folder_changed", e.code)
            }
            app.deleteRecursively()
        }
    }

    @Test fun aFolderMovedAwayAndReplacedByALinkIsStillReadFromTheOpenedOne() {
        val memory = directory("memory/app").also { File(it, "index.html").writeText("private") }
        val site = directory("workspace/site")
        directory("workspace/site/app").also { File(it, "index.html").writeText("public") }
        open("/var/senko/workspace/site/app")!!.use { opened ->
            site.renameTo(File(root, "workspace/moved"))
            Os.symlink(memory.parentFile!!.path, site.path)
            // The path now leads to memory; the opened directory is still the one that was checked.
            val packed = PublishPacker.pack(opened, "app")
            assertEquals(listOf("public"), packed.files.map { String(it.data) })
        }
    }
}
