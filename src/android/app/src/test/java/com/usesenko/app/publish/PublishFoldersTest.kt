package com.usesenko.app.publish

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.nio.file.Files

/** Runs on the test-only NIO directory; the descriptor one the app uses is covered on a device. */
class PublishFoldersTest {
    @get:Rule val temporary = TemporaryFolder()

    private fun directory(path: String): File = File(temporary.root, path).apply { mkdirs() }

    private fun mounts() = listOf(
        "/var/senko/workspace" to directory("sessions/chat-1/workspace").path,
        "/var/senko/shared" to directory("global/shared").path,
        "/var/senko/mounts/vault" to directory("vault").path,
    )

    private fun open(guestPath: String, mounts: List<Pair<String, String>> = mounts()) =
        PublishFolders.open(mounts, guestPath) { source -> NioPublishDirectory.open(File(source)) }

    @Test fun aFolderResolvesInsideThisChatsOwnMounts() {
        val app = directory("sessions/chat-1/workspace/trip").also { File(it, "index.html").writeText("x") }
        directory("vault/site").also { File(it, "site.txt").writeText("x") }
        assertEquals(listOf("index.html"), open("/var/senko/workspace/trip")!!.names())
        assertEquals(listOf("site.txt"), open("/var/senko/mounts/vault/site")!!.names())
        assertNull(open("/var/senko/workspace/missing"))
        // A file is not a folder.
        assertTrue(File(app, "index.html").isFile)
        assertNull(open("/var/senko/workspace/trip/index.html"))
    }

    @Test fun whatThisChatDoesNotHaveMountedDoesNotResolve() {
        directory("sessions/chat-2/workspace/secret")
        directory("other-vault/site")
        assertNull(open("/var/senko/workspace/secret"))
        assertNull(open("/var/senko/mounts/other-vault/site"))
        assertNull(open("/var/senko/attachments/x"))
        assertNull(open("/var/senko/workspace/trip", emptyList()))
    }

    @Test fun aLinkAnywhereOnThePathIsRefused() {
        val memory = directory("global/memory").also { File(it, "index.html").writeText("private") }
        directory("global/memory/deep")
        val workspace = directory("sessions/chat-1/workspace")
        Files.createSymbolicLink(File(workspace, "last").toPath(), memory.toPath())
        Files.createSymbolicLink(File(workspace, "parent").toPath(), memory.toPath())
        directory("sessions/chat-1/workspace/real/app")
        Files.createSymbolicLink(File(workspace, "real/linked").toPath(), memory.toPath())

        assertNull(open("/var/senko/workspace/last"))
        assertNull(open("/var/senko/workspace/parent/deep"))
        assertNull(open("/var/senko/workspace/real/linked"))
        assertNull(open("/var/senko/workspace/real/../real/app"))
        assertNotNull(open("/var/senko/workspace/real/app"))
    }

    @Test fun aMountWhoseSourceIsALinkIsRefused() {
        val elsewhere = directory("elsewhere/app")
        Files.createSymbolicLink(File(temporary.root, "linked-mount").toPath(), elsewhere.parentFile!!.toPath())
        val mounts = listOf("/var/senko/mounts/vault" to File(temporary.root, "linked-mount").path)
        assertNull(open("/var/senko/mounts/vault/app", mounts))
    }

    @Test fun aParentSwappedForALinkAfterTheFolderWasOpenedIsFolderChanged() {
        val memory = directory("global/memory/app").also { File(it, "index.html").writeText("private") }
        val app = directory("sessions/chat-1/workspace/site/app").also { File(it, "index.html").writeText("x") }
        val opened = open("/var/senko/workspace/site/app")!!
        assertEquals(1, PublishPacker.pack(opened, "app").files.size)

        app.parentFile!!.deleteRecursively()
        Files.createSymbolicLink(app.parentFile!!.toPath(), memory.parentFile!!.toPath())
        try {
            val packed = PublishPacker.pack(opened, "app")
            fail("A folder reached through a link was packed: " + packed.files.map { String(it.data) })
        } catch (e: PublishException) {
            assertEquals("folder_changed", e.code)
        }
    }

    @Test fun aSubfolderSwappedForALinkWhileItIsPackedIsNeverRead() {
        val memory = directory("global/memory").also { File(it, "notes.txt").writeText("private") }
        val app = directory("sessions/chat-1/workspace/app").also {
            File(it, "index.html").writeText("x")
            File(it, "sub").mkdirs()
            File(it, "sub/notes.txt").writeText("public")
        }
        var swapped = false
        try {
            val packed = PublishPacker.pack(open("/var/senko/workspace/app")!!, "app") {
                if (!swapped) {
                    swapped = true
                    File(app, "sub").deleteRecursively()
                    Files.createSymbolicLink(File(app, "sub").toPath(), memory.toPath())
                }
            }
            fail("Packed after the swap: " + packed.files.map { String(it.data) })
        } catch (e: PublishException) {
            assertEquals("folder_changed", e.code)
        }
    }

    @Test fun onlyThePersonInThisChatCounts() {
        fun there(session: String?, someone: Boolean = true, main: Boolean = true, shown: String? = "chat-1") =
            PublishPresence.inChat(session, someone, main, shown)
        assertTrue(there("chat-1"))
        // Senko is open, but on another chat, on Home, or in another window such as an editor.
        assertFalse(there("chat-1", shown = "chat-2"))
        assertFalse(there("chat-1", shown = null))
        assertFalse(there("chat-1", main = false))
        // In the background or locked.
        assertFalse(there("chat-1", someone = false))
        // The terminal belongs to no chat; it needs Senko in front and nothing more.
        assertTrue(there(null, main = false, shown = null))
        assertFalse(there(null, someone = false))
    }
}
