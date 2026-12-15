package com.usesenko.app.share

import java.io.File
import java.nio.file.Files
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.assertNull
import org.junit.Test

/** A file:// share from another app may name its own or the person's files, never Senko's private storage. */
class ShareFilePolicyTest {
    private val base: File = Files.createTempDirectory("share-policy").toFile().canonicalFile
    private val app = File(base, "data/user/0/com.usesenko.app").apply { mkdirs() }
    private val database = File(app, "databases/senko.db").apply { parentFile!!.mkdirs(); writeText("private") }
    private val outside = File(base, "storage/emulated/0/Download/report.pdf").apply { parentFile!!.mkdirs(); writeText("public") }
    private val roots = listOf(app)

    @After fun cleanUp() { base.deleteRecursively() }

    @Test fun aFileOutsideSenkosStorageIsRead() {
        assertEquals(outside, ShareFilePolicy.readable(outside.path, roots))
    }

    @Test fun senkosOwnFilesAreRefused() {
        assertNull(ShareFilePolicy.readable(database.path, roots))
        assertNull(ShareFilePolicy.readable(app.path, roots))
        assertNull(ShareFilePolicy.readable(File(outside.parentFile, "../../../../data/user/0/com.usesenko.app/databases/senko.db").path, roots))
    }

    @Test fun aLinkIntoSenkosStorageIsRefused() {
        val link = File(base, "storage/emulated/0/Download/innocent.pdf")
        Files.createSymbolicLink(link.toPath(), database.toPath())
        assertNull(ShareFilePolicy.readable(link.path, roots))
        val folderLink = File(base, "elsewhere").also { Files.createSymbolicLink(it.toPath(), app.toPath()) }
        assertNull(ShareFilePolicy.readable(File(folderLink, "databases/senko.db").path, roots))
    }

    @Test fun aSiblingWithTheSamePrefixIsNotInside() {
        val sibling = File(base, "data/user/0/com.usesenko.app.other/file.txt").apply { parentFile!!.mkdirs(); writeText("x") }
        assertEquals(sibling, ShareFilePolicy.readable(sibling.path, roots))
    }

    @Test fun kernelFileSystemsAreRefused() {
        // /proc/self/fd/N names any open descriptor (a deleted file, a memfd), /dev and /sys are not files people share.
        for (path in listOf("/proc/self/fd/3", "/proc/self/environ", "/proc/1/root/etc/hosts", "/dev/fd/0", "/dev/stdin", "/sys/kernel/notes"))
            assertNull(path, ShareFilePolicy.readable(path, roots))
        val link = File(base, "storage/emulated/0/Download/fd").also { Files.createSymbolicLink(it.toPath(), File("/dev/fd/0").toPath()) }
        assertNull(ShareFilePolicy.readable(link.path, roots))
    }

    @Test fun aNameThatNoLongerResolvesIsRefused() {
        // A dangling link must not fall back to its nearest resolvable parent.
        val gone = File(base, "storage/emulated/0/Download/gone.pdf").apply { writeText("x") }
        val link = File(base, "storage/emulated/0/Download/link.pdf").also { Files.createSymbolicLink(it.toPath(), gone.toPath()) }
        gone.delete()
        assertNull(ShareFilePolicy.readable(link.path, roots))
    }

    @Test fun theOpenedDescriptorMustBeTheCheckedFile() {
        assertTrue(ShareFilePolicy.openedIsChecked(outside, outside.path, roots))
        assertFalse(ShareFilePolicy.openedIsChecked(outside, null, roots))
        assertFalse(ShareFilePolicy.openedIsChecked(outside, outside.path + " (deleted)", roots))
        assertFalse(ShareFilePolicy.openedIsChecked(outside, database.path, roots))
        assertFalse(ShareFilePolicy.openedIsChecked(outside, "/memfd:x (deleted)", roots))
        assertFalse(ShareFilePolicy.openedIsChecked(database, database.path, roots))
    }

    @Test fun senkosFoldersOnEveryVolumeAreItsOwn() {
        fun dir(path: String) = File(base, path).apply { mkdirs() }
        val context = object : android.content.ContextWrapper(null) {
            override fun getDataDir() = app
            override fun getFilesDir() = dir("data/user/0/com.usesenko.app/files")
            override fun createDeviceProtectedStorageContext(): android.content.Context = this
            override fun getExternalFilesDir(type: String?) = dir("sd/Android/data/com.usesenko.app/files")
            override fun getExternalCacheDir() = dir("sd/Android/data/com.usesenko.app/cache")
            override fun getExternalFilesDirs(type: String?) = arrayOf(dir("sd/Android/data/com.usesenko.app/files"), dir("card/Android/data/com.usesenko.app/files"))
            override fun getObbDir() = dir("sd/Android/obb/com.usesenko.app")
            override fun getObbDirs() = arrayOf(dir("sd/Android/obb/com.usesenko.app"), dir("card/Android/obb/com.usesenko.app"))
            @Suppress("OVERRIDE_DEPRECATION")
            override fun getExternalMediaDirs() = arrayOf(dir("sd/Android/media/com.usesenko.app"), dir("card/Android/media/com.usesenko.app"))
        }
        val roots = ShareFilePolicy.privateRoots(context).map { it.canonicalFile }.toSet()
        for (owned in listOf("sd/Android/media/com.usesenko.app", "card/Android/media/com.usesenko.app",
            "card/Android/obb/com.usesenko.app", "card/Android/data/com.usesenko.app", "sd/Android/data/com.usesenko.app"))
            assertTrue(owned, File(base, owned).canonicalFile in roots)
        val shared = File(base, "card/Android/media/com.usesenko.app/a.jpg").apply { writeText("x") }
        assertNull(ShareFilePolicy.readable(shared.path, roots.toList()))
    }

    @Test fun nothingNamedIsNothingRead() {
        assertNull(ShareFilePolicy.readable(null, roots))
        assertNull(ShareFilePolicy.readable("", roots))
        assertNull(ShareFilePolicy.readable("relative/path.txt", roots))
        assertNull(ShareFilePolicy.readable(File(base, "missing.txt").path, roots))
        assertNull(ShareFilePolicy.readable(base.path, roots))
    }
}
