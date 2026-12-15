package com.usesenko.app.sandbox

import java.io.File
import java.io.IOException
import java.nio.file.Files
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class GuestFolderFilesTest {
    @get:Rule val temporary = TemporaryFolder()

    private val root by lazy { temporary.newFolder("mount") }
    private val outside by lazy { temporary.newFolder("app").let { File(it, "app.db").apply { writeText("made-up app data") } } }

    private fun link(at: File, to: File) {
        at.parentFile.mkdirs()
        Files.createSymbolicLink(at.toPath(), to.toPath())
    }

    @Test fun plainFilesReadAndWrite() {
        val file = File(root, "notes.md")
        GuestFolderFiles.writeText(root, file, "first")
        assertEquals("first", GuestFolderFiles.readText(root, file))
        GuestFolderFiles.writeText(root, file, "second")
        assertEquals("second", GuestFolderFiles.readText(root, file))
        File(root, "nested").mkdirs()
        GuestFolderFiles.write(root, File(root, "nested/data"), byteArrayOf(1, 2, 3))
        assertArrayEquals(byteArrayOf(1, 2, 3), GuestFolderFiles.readBytes(root, File(root, "nested/data")))
        // No temporary file is left behind.
        assertEquals(setOf("notes.md", "nested"), root.list()!!.toSet())
    }

    @Test fun linksReadAsMissing() {
        link(File(root, "file"), outside)
        link(File(root, "dangling"), File(outside.parentFile, "missing"))
        link(File(root, "folder"), outside.parentFile)
        link(File(root, "relative"), File("../app/app.db"))
        for (name in listOf("file", "dangling", "folder/app.db", "relative")) {
            assertNull(name, GuestFolderFiles.readText(root, File(root, name)))
            assertFalse(name, GuestFolderFiles.isPlainFile(root, File(root, name)))
            assertNull(name, GuestFolderFiles.openInput(root, File(root, name)))
        }
        assertTrue(GuestFolderFiles.isPresent(File(root, "dangling")))
        assertTrue(GuestFolderFiles.isLink(File(root, "file")))
    }

    @Test fun pathsOutsideTheRootAreRefused() {
        assertNull(GuestFolderFiles.readText(root, outside))
        assertNull(GuestFolderFiles.readText(root, File(root, "../app/app.db")))
        assertNull(GuestFolderFiles.readText(root, root))
    }

    @Test fun writesReplaceALinkAndNeverWriteThroughIt() {
        val file = File(root, "servers.json")
        link(file, outside)
        GuestFolderFiles.writeText(root, file, "new")
        assertEquals("made-up app data", outside.readText())
        assertFalse(Files.isSymbolicLink(file.toPath()))
        assertEquals("new", file.readText())
        val dangling = File(outside.parentFile, "created-through-link")
        link(File(root, "SOUL.md"), dangling)
        GuestFolderFiles.writeText(root, File(root, "SOUL.md"), "soul")
        assertFalse(dangling.exists())
    }

    @Test fun writesBelowALinkedFolderFail() {
        link(File(root, "folder"), outside.parentFile)
        try {
            GuestFolderFiles.writeText(root, File(root, "folder/app.db"), "bad")
            fail("wrote below a linked folder")
        } catch (_: IOException) {
        }
        assertEquals("made-up app data", outside.readText())
    }

    @Test fun deleteRemovesTheLinkOnly() {
        link(File(root, "file"), outside)
        assertTrue(GuestFolderFiles.delete(root, File(root, "file")))
        assertTrue(outside.exists())
        assertFalse(GuestFolderFiles.isPresent(File(root, "file")))
    }

    @Test fun oversizedFilesAreNotRead() {
        val file = File(root, "big").apply { writeBytes(ByteArray(10)) }
        assertNull(GuestFolderFiles.readBytes(root, file, limit = 9))
        assertEquals(10, GuestFolderFiles.readBytes(root, file, limit = 10)!!.size)
    }

    @Test fun deleteTreeRemovesLinksButNeverWhatTheyPointTo() {
        // Kotlin's File.deleteRecursively enters a linked folder and empties it.
        val chat = File(root, "chat").apply { mkdirs() }
        File(chat, "workspace/sub").mkdirs()
        File(chat, "workspace/sub/own.txt").writeText("own")
        link(File(chat, "workspace/databases"), outside.parentFile)
        link(File(chat, "workspace/app.db"), outside)
        assertTrue(GuestFolderFiles.deleteTree(chat))
        assertFalse(GuestFolderFiles.isPresent(chat))
        assertEquals("made-up app data", outside.readText())
        assertTrue(GuestFolderFiles.deleteTree(File(root, "missing")))
        val linkedRoot = File(root, "linked-root")
        link(linkedRoot, outside.parentFile)
        assertTrue(GuestFolderFiles.deleteTree(linkedRoot))
        assertTrue(outside.exists())
    }

    @Test fun readsSayWhyThereIsNoContent() {
        File(root, "plain").writeText("text")
        link(File(root, "link"), outside)
        File(root, "folder").mkdirs()
        File(root, "big").writeBytes(ByteArray(10))
        link(File(root, "linked-folder"), outside.parentFile)
        assertEquals("text", (GuestFolderFiles.read(root, File(root, "plain")) as GuestFolderFiles.Read.Bytes).bytes.toString(Charsets.UTF_8))
        assertEquals(GuestFolderFiles.Read.Missing, GuestFolderFiles.read(root, File(root, "missing")))
        assertEquals(GuestFolderFiles.Read.Link, GuestFolderFiles.read(root, File(root, "link")))
        assertEquals(GuestFolderFiles.Read.Link, GuestFolderFiles.read(root, File(root, "linked-folder/app.db")))
        assertEquals(GuestFolderFiles.Read.Unreadable, GuestFolderFiles.read(root, File(root, "folder")))
        assertEquals(GuestFolderFiles.Read.TooLarge, GuestFolderFiles.read(root, File(root, "big"), limit = 9))
        assertEquals("", GuestFolderFiles.readTextForUpdate(root, File(root, "missing")))
        assertEquals("", GuestFolderFiles.readTextForUpdate(root, File(root, "link")))
        for (name in listOf("big", "folder")) {
            try {
                GuestFolderFiles.readTextForUpdate(root, File(root, name), limit = 9)
                fail("$name read for an update")
            } catch (_: IOException) {
            }
        }
        assertTrue(GuestFolderFiles.Read.TooLarge.blocksUpdate)
        assertFalse(GuestFolderFiles.Read.Link.blocksUpdate)
    }

    @Test fun theStartupSweepRemovesRuleBreakingLinksOnlyInAppFolders() {
        val files = temporary.newFolder("files")
        val memory = File(files, "senko-global/memory").apply { mkdirs() }
        val workspace = File(files, "senko-sessions/chat/workspace/a").apply { mkdirs() }.parentFile
        File(memory, "GLOBAL.md").writeText("own")
        link(File(memory, "escape"), File("../../../app/app.db"))
        link(File(memory, "absolute"), outside)
        link(File(memory, "good"), File("GLOBAL.md"))
        link(File(workspace, "a/up"), File(".."))
        link(File(workspace, "a/mid"), File("x/../../.."))
        link(File(workspace, "a/over"), File("../.."))
        link(File(workspace, "linked"), outside.parentFile)
        // Not an app folder: a connected folder lives elsewhere, and other app files are left alone.
        val other = File(files, "connected").apply { mkdirs() }
        link(File(other, "escape"), File("../../app/app.db"))
        val sweep = SandboxKernel.sweepAppFolderLinks(files)
        assertEquals(GuestFolderFiles.Sweep(removed = 5, failed = 0), sweep)
        for (name in listOf("escape", "absolute")) assertFalse(name, GuestFolderFiles.isPresent(File(memory, name)))
        for (name in listOf("a/mid", "a/over", "linked")) assertFalse(name, GuestFolderFiles.isPresent(File(workspace, name)))
        assertTrue(GuestFolderFiles.isLink(File(memory, "good")))
        assertTrue(GuestFolderFiles.isLink(File(workspace, "a/up")))
        assertTrue(GuestFolderFiles.isLink(File(other, "escape")))
        assertEquals("made-up app data", outside.readText())
        assertEquals(GuestFolderFiles.Sweep(0, 0), SandboxKernel.sweepAppFolderLinks(files))
    }

    @Test fun theStartupSweepRunsOncePerAppVersion() {
        val files = temporary.newFolder("files-once")
        val memory = File(files, "senko-global/memory").apply { mkdirs() }
        val marker = File(temporary.newFolder("no-backup"), "link-sweep-version")
        link(File(memory, "escape"), File("../../x"))
        assertEquals(GuestFolderFiles.Sweep(1, 0), SandboxKernel.sweepAppFolderLinksOncePerVersion(files, marker, "7"))
        assertEquals("7", marker.readText())
        link(File(memory, "later"), File("../../x"))
        assertNull(SandboxKernel.sweepAppFolderLinksOncePerVersion(files, marker, "7"))
        assertTrue(GuestFolderFiles.isLink(File(memory, "later")))
        assertEquals(GuestFolderFiles.Sweep(1, 0), SandboxKernel.sweepAppFolderLinksOncePerVersion(files, marker, "8"))
        assertEquals("8", marker.readText())
    }

    @Test fun theRuleMatchesTheRuntimes() {
        assertTrue(GuestFolderFiles.linkKeepsRule(0, "a/b"))
        assertTrue(GuestFolderFiles.linkKeepsRule(2, "../../x"))
        assertTrue(GuestFolderFiles.linkKeepsRule(0, "./."))
        assertFalse(GuestFolderFiles.linkKeepsRule(1, "../../x"))
        assertFalse(GuestFolderFiles.linkKeepsRule(3, "a/../b"))
        assertFalse(GuestFolderFiles.linkKeepsRule(3, "/etc"))
    }

    @Test fun aWritableMountHoldingAReadOnlyOneBecomesReadOnly() {
        val mounts = listOf(
            RustDirectoryMount("/storage/Docs", "/var/senko/mounts/docs", readOnly = false),
            RustDirectoryMount("/storage/Docs/Private", "/var/senko/mounts/private", readOnly = true),
            RustDirectoryMount("/storage/Docs/Private/Drafts", "/var/senko/mounts/drafts", readOnly = false),
            RustDirectoryMount("/storage/Docs-other", "/var/senko/mounts/other", readOnly = false),
            RustDirectoryMount("/data/files/senko-global/memory", "/var/senko/memory", readOnly = false),
        )
        val (checked, changed) = readOnlyWhereNested(mounts)
        assertEquals(1, changed)
        assertEquals(listOf(true, true, false, false, false), checked.map { it.readOnly })
        assertEquals(mounts.map { it.target }, checked.map { it.target })
        assertEquals(0, readOnlyWhereNested(mounts.filter { !it.readOnly }).second)
    }

    @Test fun aCheckedNameIsOpenedFromTheResolvedRootOneNameAtATime() {
        // On the device the opener walks the names by descriptor and opens the last one without waiting
        // (GuestFolderFilesDeviceTest: a FIFO or a linked folder swapped in after the check); a desktop JVM has no
        // android.system.Os, so it opens by path.
        assertFalse("descriptors exist only on the device", com.usesenko.app.sandbox.offload.FdFolder.available)
        File(root, "css").mkdirs()
        val file = File(root, "css/site.css").apply { writeText("made up") }
        val calls = mutableListOf<String>()
        val saved = GuestFolderFiles.channelOpener
        GuestFolderFiles.channelOpener = GuestFolderFiles.ChannelOpener { anchor, names -> calls += "open $anchor $names"; null }
        try {
            assertNull(GuestFolderFiles.openChannel(root, file) { calls += "checked" })
            assertEquals(listOf("checked", "open ${root.canonicalFile} [css, site.css]"), calls)
            calls.clear()
            val pinned = File("/made-up/resolved/root")
            assertNull(GuestFolderFiles.openChannel(root, file, pinned))
            assertEquals("a given anchor is used as it is, never resolved again", listOf("open $pinned [css, site.css]"), calls)
            calls.clear()
            assertNull(GuestFolderFiles.openChannel(root, File(root, "missing.html")) { calls += "checked" })
            assertTrue("a name that fails the check is never opened", calls.isEmpty())
        } finally {
            GuestFolderFiles.channelOpener = saved
        }
    }

    @Test fun readsAndInputsOpenThroughTheSameNonWaitingOpener() {
        // A blocking open after the check would wait forever on a FIFO swapped in (GuestFolderFilesDeviceTest).
        val file = File(root, "notes.md").apply { writeText("made up") }
        val opened = mutableListOf<List<String>>()
        val saved = GuestFolderFiles.channelOpener
        GuestFolderFiles.channelOpener = GuestFolderFiles.ChannelOpener { anchor, names -> opened += names; saved.open(anchor, names) }
        try {
            assertEquals("made up", GuestFolderFiles.readText(root, file))
            GuestFolderFiles.openInput(root, file)!!.use { assertEquals("made up", it.readBytes().toString(Charsets.UTF_8)) }
            assertEquals(listOf(listOf("notes.md"), listOf("notes.md")), opened)
        } finally {
            GuestFolderFiles.channelOpener = saved
        }
    }

    @Test fun anOpenThatFailsIsAFailedReadNotAThrow() {
        // On the device a descriptor copy can fail (EMFILE) with an IOException; the caller sees no file, not a crash.
        val file = File(root, "notes.md").apply { writeText("made up") }
        val saved = GuestFolderFiles.channelOpener
        GuestFolderFiles.channelOpener = GuestFolderFiles.ChannelOpener { _, _ -> throw IOException("made-up descriptor failure") }
        try {
            assertEquals(GuestFolderFiles.Read.Unreadable, GuestFolderFiles.read(root, file))
            assertNull(GuestFolderFiles.openChannel(root, file))
            assertNull(GuestFolderFiles.openInput(root, file))
        } finally {
            GuestFolderFiles.channelOpener = saved
        }
    }
}
